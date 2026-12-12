// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// rename_undo_log_core.dart
// Protocol-neutral rename undo log with a reverse walk to a checkpoint.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/storage/lifo.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Records rename changes and walks them backward to a checkpoint.
///
/// The parent drives `record`, `recover`, and `takeEvent`; each action is
/// taken only while its condition is high and is otherwise ignored.
///
/// A taken `record` pushes `recordData`, a mapping change or a checkpoint
/// marker, onto a [Lifo] of [depth] entries. [canRecord] is high while no
/// walk is active, `recover` is low, and the log is not full.
///
/// A taken `recover` captures `recoverCheckpoint` and starts a walk on the
/// next cycle. [canRecover] is high while no walk is active. `recover` has
/// priority over a same-edge `record`: [canRecord] depends combinationally
/// on `recover`, so the record is not taken.
///
/// During a walk the newest entry is popped each time it is consumed. A
/// mapping entry is offered as a write-enabled [recoveryEvent] and is retained
/// until `takeEvent`. A marker for another checkpoint is discarded in one
/// cycle without an offer or an action. The marker for the captured
/// checkpoint is offered as a final event with `writeEnable` low; taking it
/// pulses [done] and ends the walk. [eventValid] and [recoveryEvent] depend
/// only on registered state.
///
/// If the log is empty during a walk, [recoveryFailed] is high for that
/// cycle and the walk ends on that edge without a final event.
///
/// [canRecord] is formed from the storage's push-with-pop admission, so the
/// netlist has a path to it from `takeEvent`. That path is never sensitized:
/// a pop requires an active walk, which holds [canRecord] low.
///
/// Synchronous `reset` empties the log and ends any walk.
/// {@category Flow Control}
class RenameUndoLog extends Module {
  /// Maximum number of retained mapping changes and markers.
  final int depth;

  /// High when a `record` would be taken.
  Logic get canRecord => output('canRecord');

  /// High when a `recover` would be taken.
  Logic get canRecover => output('canRecover');

  /// High when [recoveryEvent] offers an event.
  Logic get eventValid => output('eventValid');

  /// Newest undo entry as a recovery event, meaningful while [eventValid] is
  /// high.
  late final RecoveryEvent<Logic> recoveryEvent;

  /// High while a walk excludes records.
  Logic get busy => output('busy');

  /// High when the final event, the requested checkpoint marker, is taken.
  Logic get done => output('done');

  /// High when the log is empty before the requested marker is found.
  Logic get recoveryFailed => output('recoveryFailed');

  /// Number of retained mapping entries and checkpoint markers.
  Logic get occupancy => output('occupancy');

  /// High when every entry is retained.
  Logic get full => output('full');

  /// Creates a rename undo log driven by explicit actions.
  RenameUndoLog({
    required Logic clk,
    required Logic reset,
    required Logic record,
    required RenameUndoEntry recordData,
    required Logic recover,
    required Logic recoverCheckpoint,
    required Logic takeEvent,
    required this.depth,
    super.name = 'rename_undo_log',
  }) : super(
          definitionName: 'RenameUndoLog_D${depth}_'
              'L${recordData.logicalTagWidth}_'
              'P${recordData.physicalTagWidth}_'
              'C${recordData.checkpointTagWidth}',
        ) {
    if (depth < 1) {
      throw ArgumentError.value(depth, 'depth', 'Must be positive.');
    }
    if (recoverCheckpoint.width != recordData.checkpointTagWidth) {
      throw ArgumentError.value(recoverCheckpoint, 'recoverCheckpoint',
          'Must match the checkpoint tag width of recordData.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localRecord = addInput('record', record);
    final localRecordData = addTypedInput('recordData', recordData);
    final localRecover = addInput('recover', recover);
    final localRecoverCheckpoint = addInput(
        'recoverCheckpoint', recoverCheckpoint,
        width: recoverCheckpoint.width);
    final localTakeEvent = addInput('takeEvent', takeEvent);
    recoveryEvent = addTypedPayloadOutput(
      this,
      'recoveryEvent',
      RecoveryEvent<Logic>(
        Logic(name: 'restoredPhysicalTag', width: recordData.physicalTagWidth),
        indexWidth: recordData.logicalTagWidth,
      ),
    );

    final push = Logic(name: '${name}_push');
    final pop = Logic(name: '${name}_pop');
    final storage = Lifo<RenameUndoEntry>(localClk, localReset,
        pushEnable: push,
        pushData: localRecordData,
        popEnable: pop,
        replaceTopEnable: Const(0),
        replaceTopData: localRecordData,
        depth: depth,
        name: '${name}_storage');
    final top = storage.topData;
    final topValid = ~storage.empty;
    final active = Logic(name: '${name}_active');
    final targetCheckpoint = Logic(
        name: '${name}_target_checkpoint', width: recoverCheckpoint.width);

    addOutput('canRecord') <= ~active & ~localRecover & (~storage.full | pop);
    push <= ~active & ~localRecover & localRecord;
    addOutput('canRecover') <= ~active;

    final markerMatches =
        (top.checkpointMarker & top.checkpointTag.eq(targetCheckpoint))
            .named('${name}_marker_matches');
    final discardMarker =
        (active & topValid & top.checkpointMarker & ~markerMatches)
            .named('${name}_discard_marker');
    addOutput('eventValid') <=
        active & topValid & (~top.checkpointMarker | markerMatches);
    recoveryEvent.data <= top.stalePhysicalTag;
    recoveryEvent.index <= top.logicalTag;
    recoveryEvent.writeEnable <= ~top.checkpointMarker;
    recoveryEvent.finalEntry <= markerMatches;
    pop <= active & (discardMarker | localTakeEvent);

    final recoverTaken =
        (canRecover & localRecover).named('${name}_recover_taken');
    final finalEventTaken =
        ((localTakeEvent & eventValid) & recoveryEvent.finalEntry)
            .named('${name}_final_event_taken');
    final failed =
        (active & storage.empty).named('${name}_checkpoint_not_found');
    addOutput('busy') <= active;
    addOutput('done') <= finalEventTaken;
    addOutput('recoveryFailed') <= failed;
    addOutput('occupancy', width: storage.occupancy.width) <= storage.occupancy;
    addOutput('full') <= storage.full;

    Sequential(localClk, reset: localReset, resetValues: {
      active: 0,
      targetCheckpoint: 0,
    }, [
      If(recoverTaken, then: [
        active < 1,
        targetCheckpoint < localRecoverCheckpoint,
      ]),
      If(finalEventTaken | failed, then: [
        active < 0,
      ]),
    ]);
  }
}
