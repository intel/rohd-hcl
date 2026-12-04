// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_rename_undo_log.dart
// Reverse-order rename recovery from an undo log.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/recovery/rename_undo_log_core.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Ready/valid shell for [RenameUndoLog].
///
/// In normal operation, accepted [record] entries are pushed onto the log. An
/// offered [recover] request blocks further records, and its acceptance
/// starts a walk that pops entries in reverse order. Mapping entries become
/// write-enabled recovery [events]. Intervening checkpoint markers are
/// discarded, while the requested marker becomes a final no-op recovery
/// event.
///
/// If the log empties before finding the requested marker, [recoveryFailed]
/// pulses and recovery terminates without a success-shaped final event.
/// {@category Flow Control}
class ReadyValidRenameUndoLog extends Module {
  /// Maximum number of retained mapping changes and markers.
  final int depth;

  /// Stream recording mapping changes and checkpoint markers.
  late final ReadyValidInterface<RenameUndoEntry> record;

  /// Stream requesting rollback to a checkpoint identity.
  late final ReadyValidInterface<Logic> recover;

  /// Ordered reverse mapping updates.
  late final IrrevocableReadyValidInterface<RecoveryEvent<Logic>> events;

  /// High while the undo walk excludes normal records.
  Logic get busy => output('busy');

  /// High when the requested checkpoint marker is accepted.
  Logic get done => output('done');

  /// High when the log empties before the requested marker is found.
  Logic get recoveryFailed => output('recoveryFailed');

  /// Number of retained mapping entries and checkpoint markers.
  Logic get occupancy => output('occupancy');

  /// High when the undo log cannot accept another record.
  Logic get full => output('full');

  /// Creates a ready/valid rename undo log.
  ReadyValidRenameUndoLog({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<RenameUndoEntry> record,
    required ReadyValidInterface<Logic> recover,
    required ReadyValidInterface<RecoveryEvent<Logic>> events,
    required this.depth,
    super.name = 'ready_valid_rename_undo_log',
  }) : super(
          definitionName: 'ReadyValidRenameUndoLog_D${depth}_'
              'L${record.data.logicalTagWidth}_'
              'P${record.data.physicalTagWidth}_'
              'C${record.data.checkpointTagWidth}',
        ) {
    if (recover.data.width != record.data.checkpointTagWidth ||
        events.data.indexWidth != record.data.logicalTagWidth ||
        events.data.data.width != record.data.physicalTagWidth) {
      throw ArgumentError('Undo and recovery widths must match.');
    }
    record.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    recover.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    events.requireConsumerComposableWith(ReadyValidContract.irrevocable,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.record = addPairInterface(record, PairRole.consumer,
        uniquify: (original) => 'record_$original');
    this.recover = addPairInterface(recover, PairRole.consumer,
        uniquify: (original) => 'recover_$original');
    this.events = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<RecoveryEvent<Logic>>(events.data.clone()),
      events,
      PairRole.provider,
      uniquify: (original) => 'events_$original',
    );

    final recordAction = Logic(name: '${name}_record');
    final recordData = cloneTypedPayload(this.record.data);
    final recoverAction = Logic(name: '${name}_recover');
    final recoverCheckpoint = cloneInterfacePayload(this.recover.data);
    final takeEvent = Logic(name: '${name}_take_event');
    final core = RenameUndoLog(
      clk: localClk,
      reset: localReset,
      record: recordAction,
      recordData: recordData,
      recover: recoverAction,
      recoverCheckpoint: recoverCheckpoint,
      takeEvent: takeEvent,
      depth: depth,
      name: '${name}_core',
    );
    ReadyValidIngressAttachmentPolicy<RenameUndoEntry>(
      supportsSameCycleReplacement: false,
      storageDepth: depth,
      coreGatesAccept: true,
    ).attach(
      upstream: this.record,
      canAccept: core.canRecord,
      accept: recordAction,
      payload: recordData,
    );
    ReadyValidIngressAttachmentPolicy<Logic>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    ).attach(
      upstream: this.recover,
      canAccept: core.canRecover,
      accept: recoverAction,
      payload: recoverCheckpoint,
    );

    // The recovered-state field may be any payload of the physical tag width.
    final offer = cloneTypedPayload(this.events.data);
    connectPackedPayload(offer.data, core.recoveryEvent.data.packed);
    offer.index <= core.recoveryEvent.index;
    offer.finalEntry <= core.recoveryEvent.finalEntry;
    offer.writeEnable <= core.recoveryEvent.writeEnable;
    ReadyValidEgressAttachmentPolicy<RecoveryEvent<Logic>>(
      coreGatesTransfer: true,
    ).attach(
      downstream: this.events,
      offerValid: core.eventValid,
      payload: offer,
      transfer: takeEvent,
    );

    addOutput('busy') <= core.busy;
    addOutput('done') <= core.done;
    addOutput('recoveryFailed') <= core.recoveryFailed;
    addOutput('occupancy', width: core.occupancy.width) <= core.occupancy;
    addOutput('full') <= core.full;
  }
}
