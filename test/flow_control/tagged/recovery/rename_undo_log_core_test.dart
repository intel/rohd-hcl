// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// rename_undo_log_core_test.dart
// Tests direct and ready/valid rename undo-log actions and their RTL.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

RenameUndoEntry _entry() => RenameUndoEntry(
    logicalTagWidth: 2, physicalTagWidth: 3, checkpointTagWidth: 2);

class _UndoLogHarness extends Module {
  _UndoLogHarness({required bool readyValid}) {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final record = addInput('record', Logic());
    final recover = addInput('recover', Logic());
    final takeEvent = addInput('takeEvent', Logic());
    final recoverCheckpoint =
        addInput('recoverCheckpoint', Logic(width: 2), width: 2);
    final incoming = _entry();
    incoming.logicalTag <= addInput('logicalIn', Logic(width: 2), width: 2);
    incoming.stalePhysicalTag <= addInput('staleIn', Logic(width: 3), width: 3);
    incoming.checkpointMarker <= addInput('markerIn', Logic());
    incoming.checkpointTag <=
        addInput('checkpointIn', Logic(width: 2), width: 2);

    final Module log;
    final Logic canRecord;
    final Logic canRecover;
    final Logic eventValid;
    final RecoveryEvent<Logic> event;
    if (readyValid) {
      final records = ReadyAndValidInterface(incoming)..valid.gets(record);
      final recoveries = ReadyAndValidInterface(recoverCheckpoint)
        ..valid.gets(recover);
      final events = ReadyAndValidInterface(RecoveryEvent<Logic>(
          Logic(name: 'undoMapping', width: 3),
          indexWidth: 2))
        ..ready.gets(takeEvent);
      log = ReadyValidRenameUndoLog(
        clk: clk,
        reset: reset,
        record: records,
        recover: recoveries,
        events: events,
        depth: 3,
      );
      canRecord = records.ready;
      canRecover = recoveries.ready;
      eventValid = events.valid;
      event = events.data;
    } else {
      final core = RenameUndoLog(
        clk: clk,
        reset: reset,
        record: record,
        recordData: incoming,
        recover: recover,
        recoverCheckpoint: recoverCheckpoint,
        takeEvent: takeEvent,
        depth: 3,
      );
      log = core;
      canRecord = core.canRecord;
      canRecover = core.canRecover;
      eventValid = core.eventValid;
      event = core.recoveryEvent;
    }

    addOutput('canRecord') <= canRecord;
    addOutput('canRecover') <= canRecover;
    addOutput('eventValid') <= eventValid;
    addOutput('eventData', width: 3) <= event.data;
    addOutput('eventIndex', width: 2) <= event.index;
    addOutput('writeEnable') <= event.writeEnable;
    addOutput('finalEntry') <= event.finalEntry;
    for (final status in [
      'busy',
      'done',
      'recoveryFailed',
      'occupancy',
      'full',
    ]) {
      final signal = log.output(status);
      addOutput(status, width: signal.width) <= signal;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  final vectors = [
    Vector({
      'clk': 0,
      'reset': 1,
      'record': 0,
      'recover': 0,
      'takeEvent': 0,
      'recoverCheckpoint': 0,
      'logicalIn': 0,
      'staleIn': 0,
      'markerIn': 0,
      'checkpointIn': 0,
    }, {}),
    Vector({
      'clk': 1
    }, {
      'occupancy': 0,
      'busy': 0,
      'canRecord': 1,
      'canRecover': 1,
      'eventValid': 0,
    }),
    // A take offered without an event is ignored.
    Vector({'clk': 0, 'reset': 0, 'takeEvent': 1}, {'eventValid': 0}),
    Vector({'clk': 1}, {'occupancy': 0, 'busy': 0, 'recoveryFailed': 0}),
    Vector(
        {'clk': 0, 'takeEvent': 0, 'record': 1, 'logicalIn': 3, 'staleIn': 5},
        {'canRecord': 1}),
    Vector({'clk': 1}, {'occupancy': 1}),
    // A recover has priority over a record offered on the same edge.
    Vector({
      'clk': 0,
      'recover': 1,
      'recoverCheckpoint': 3,
      'logicalIn': 2,
      'staleIn': 6,
    }, {
      'canRecord': 0,
      'canRecover': 1,
    }),
    Vector({
      'clk': 1
    }, {
      'busy': 1,
      'occupancy': 1,
      'eventValid': 1,
      'eventIndex': 3,
      'eventData': 5,
      'writeEnable': 1,
      'finalEntry': 0,
    }),
    // A walk ignores both requests and retains a stalled event.
    Vector({'clk': 0}, {'canRecord': 0, 'canRecover': 0, 'eventValid': 1}),
    Vector({'clk': 1},
        {'occupancy': 1, 'eventValid': 1, 'eventIndex': 3, 'eventData': 5}),
    // The log empties before a marker for checkpoint 3 is found.
    Vector({'clk': 0, 'record': 0, 'recover': 0, 'takeEvent': 1},
        {'eventValid': 1, 'done': 0, 'recoveryFailed': 0}),
    Vector({
      'clk': 1
    }, {
      'occupancy': 0,
      'busy': 1,
      'eventValid': 0,
      'recoveryFailed': 1,
      'done': 0,
    }),
    Vector({'clk': 0}, {'recoveryFailed': 1}),
    Vector({'clk': 1}, {'busy': 0, 'recoveryFailed': 0, 'canRecover': 1}),
    // Marker 1, a mapping, and marker 2 fill the log.
    Vector({
      'clk': 0,
      'takeEvent': 0,
      'record': 1,
      'markerIn': 1,
      'checkpointIn': 1,
      'logicalIn': 0,
      'staleIn': 0,
    }, {
      'canRecord': 1
    }),
    Vector({'clk': 1}, {'occupancy': 1}),
    Vector({
      'clk': 0,
      'markerIn': 0,
      'checkpointIn': 0,
      'logicalIn': 1,
      'staleIn': 2,
    }, {}),
    Vector({'clk': 1}, {'occupancy': 2, 'full': 0}),
    Vector({'clk': 0, 'markerIn': 1, 'checkpointIn': 2, 'logicalIn': 0}, {}),
    Vector({'clk': 1}, {'occupancy': 3, 'full': 1, 'canRecord': 0}),
    // A record offered at capacity is ignored.
    Vector({'clk': 0, 'markerIn': 0, 'logicalIn': 2, 'staleIn': 7},
        {'canRecord': 0}),
    Vector({'clk': 1}, {'occupancy': 3}),
    Vector({'clk': 0, 'record': 0, 'recover': 1, 'recoverCheckpoint': 1},
        {'canRecover': 1}),
    Vector({'clk': 1}, {'busy': 1, 'occupancy': 3, 'eventValid': 0}),
    // Marker 2 is discarded without a take; the target stays checkpoint 1.
    Vector(
        {'clk': 0, 'recoverCheckpoint': 2}, {'canRecover': 0, 'eventValid': 0}),
    Vector({
      'clk': 1
    }, {
      'occupancy': 2,
      'eventValid': 1,
      'eventIndex': 1,
      'eventData': 2,
      'writeEnable': 1,
      'finalEntry': 0,
    }),
    Vector({'clk': 0, 'recover': 0, 'takeEvent': 1}, {'done': 0}),
    Vector({
      'clk': 1
    }, {
      'occupancy': 1,
      'eventValid': 1,
      'eventIndex': 0,
      'eventData': 0,
      'writeEnable': 0,
      'finalEntry': 1,
      'done': 1,
    }),
    Vector({'clk': 0}, {'busy': 1, 'done': 1}),
    Vector({
      'clk': 1
    }, {
      'occupancy': 0,
      'busy': 0,
      'done': 0,
      'eventValid': 0,
      'recoveryFailed': 0,
      'canRecord': 1,
      'canRecover': 1,
    }),
  ];
  for (final readyValid in [false, true]) {
    final boundary = readyValid ? 'ready/valid' : 'direct actions';
    test('undo log walks back, discards markers, and fails: $boundary',
        () async {
      final dut = _UndoLogHarness(readyValid: readyValid);
      await dut.build();
      await SimCompare.checkFunctionalVector(dut, vectors);
      checkIverilogVector(dut, vectors);
    });
  }

  test('undo log rejects a zero depth and a mismatched checkpoint width', () {
    RenameUndoLog core({required int depth, required int checkpointWidth}) =>
        RenameUndoLog(
          clk: Logic(),
          reset: Logic(),
          record: Logic(),
          recordData: _entry(),
          recover: Logic(),
          recoverCheckpoint: Logic(width: checkpointWidth),
          takeEvent: Logic(),
          depth: depth,
        );
    expect(() => core(depth: 0, checkpointWidth: 2), throwsArgumentError);
    expect(() => core(depth: 3, checkpointWidth: 3), throwsArgumentError);
    expect(
      () => ReadyValidRenameUndoLog(
        clk: Logic(),
        reset: Logic(),
        record: ReadyAndValidInterface(_entry()),
        recover: ReadyAndValidInterface(Logic(width: 2)),
        events: ReadyAndValidInterface(
            RecoveryEvent<Logic>(Logic(width: 3), indexWidth: 2)),
        depth: 0,
      ),
      throwsArgumentError,
    );
  });
}
