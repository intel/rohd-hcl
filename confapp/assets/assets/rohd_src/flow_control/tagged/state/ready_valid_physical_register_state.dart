// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_physical_register_state.dart
// Composable physical-register readiness and value storage.
//
// 2026 September 6
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/completion/execution_writeback.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/physical_register_state_core.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/ready_valid_multi_scoreboard.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/contracts/memory.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';
import 'package:rohd_hcl/src/memory/storage/register_file.dart';

/// Selects whether a writeback may change physical-register state.
typedef PhysicalWritebackPredicate<LogicType extends Logic> = Logic Function(
    ExecutionWritebackEvent<LogicType> writeback);

/// Extracts a value from a writeback for a wakeup or register-file write.
typedef PhysicalWritebackValue<LogicType extends Logic> = Logic Function(
    ExecutionWritebackEvent<LogicType> writeback);

/// Creates the data-port shape used by a physical-register state.
typedef PhysicalWritePortFactory = DataPortInterface Function({
  required int valueWidth,
  required int tagWidth,
  required String name,
});

/// Configures implementation-specific write-port fields such as lane masks.
typedef PhysicalWritePortConfigurer<LogicType extends Logic> = void Function({
  required DataPortInterface port,
  required ExecutionWritebackEvent<LogicType> writeback,
});

DataPortInterface _defaultPhysicalWritePortFactory({
  required int valueWidth,
  required int tagWidth,
  required String name,
}) =>
    DataPortInterface(valueWidth, tagWidth);

/// Ready/valid shell for [PhysicalRegisterState].
///
/// The core owns the repeated mechanism shared by out-of-order backends:
/// a register-file binding, a direct-index busy scoreboard, combinational read
/// ports, and writeback-to-ready updates. Backend-specific eligibility and
/// storage formats remain policy callbacks. A writeback that is not eligible
/// is consumed and reported through the suppressed-writebacks output without
/// modifying either physical state domain.
///
/// When [wakeups] are supplied, eligible writebacks are held until the
/// corresponding wakeup is accepted. When restore is supplied, it atomically
/// replaces the scoreboard busy bitmap.
/// {@category Flow Control}
class ReadyValidPhysicalRegisterState<LogicType extends Logic> extends Module
    implements StateTransactionCapabilityProvider {
  /// Number of physical registers.
  final int capacity;

  /// Width of each stored register value.
  final int valueWidth;

  /// Direct-index readiness state.
  late final ReadyValidMultiScoreboard scoreboard;

  /// Capability-checked register-file implementation.
  late final RegisterFileBinding registerFile;

  /// Writeback streams consumed by this state.
  late final List<ReadyValidInterface<ExecutionWritebackEvent<LogicType>>>
      writebacks;

  /// Optional dependency wakeup streams.
  late final List<ReadyValidInterface<WakeupEvent<Logic>>> wakeups;

  /// Combinational register-file read ports.
  late final List<DataPortInterface> readPorts;

  /// Busy state returned for each read tag.
  late final List<Logic> queryBusy;

  /// Value returned for each read tag.
  late final List<Logic> readValues;

  /// High for each accepted writeback that did not change physical state.
  Logic get suppressedWritebacks => output('suppressedWritebacks');

  /// Current busy bitmap.
  Logic get busyResources => output('busyResources');

  @override
  StateTransactionCapabilities get stateTransactionCapabilities =>
      scoreboard.stateTransactionCapabilities;

  /// Creates a physical-register state composition.
  ///
  /// Custom writeback, wakeup, and write-port callbacks require a distinct
  /// [policyIdentity] or [definitionNameOverride].
  ReadyValidPhysicalRegisterState({
    required Logic clk,
    required Logic reset,
    required List<ReadyValidInterface<Logic>> markBusy,
    required List<ReadyValidInterface<ExecutionWritebackEvent<LogicType>>>
        writebacks,
    required List<Logic> readTags,
    required this.capacity,
    required this.valueWidth,
    List<ReadyValidInterface<WakeupEvent<Logic>>> wakeups = const [],
    ReadyValidInterface<Logic>? restore,
    PhysicalWritebackPredicate<LogicType>? writebackPredicate,
    PhysicalWritebackValue<LogicType>? wakeupValue,
    PhysicalWritebackValue<LogicType>? writebackValue,
    PhysicalWritePortFactory writePortFactory =
        _defaultPhysicalWritePortFactory,
    PhysicalWritePortConfigurer<LogicType>? writePortConfigurer,
    RegisterFileFunctor registerFileFunctor = flopRegisterFileFunctor,
    String policyIdentity = 'default',
    String? definitionNameOverride,
    super.name = 'ready_valid_physical_register_state',
  }) : super(
          definitionName: definitionNameOverride ??
              schemaQualifiedDefinitionName(
                'ReadyValidPhysicalRegisterState_'
                'C${capacity}_V${valueWidth}_B${markBusy.length}_'
                'W${writebacks.length}_R${readTags.length}_'
                'U${wakeups.length}_'
                '${restore == null ? '' : 'Restore_'}'
                '${registerFileFunctor.identity}_${policyIdentity}_',
                [
                  ...writebacks.map((writeback) => writeback.data),
                  ...wakeups.map((wakeup) => wakeup.data),
                ],
              ),
        ) {
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localMarkBusy = [
      for (var lane = 0; lane < markBusy.length; lane++)
        addPairInterface(markBusy[lane], PairRole.consumer,
            uniquify: (original) => 'markBusy_${lane}_$original'),
    ];
    this.writebacks = [
      for (var lane = 0; lane < writebacks.length; lane++)
        addPairInterface(writebacks[lane], PairRole.consumer,
            uniquify: (original) => 'writeback_${lane}_$original'),
    ];
    this.wakeups = [
      for (var lane = 0; lane < wakeups.length; lane++)
        addPairInterface(wakeups[lane], PairRole.provider,
            uniquify: (original) => 'wakeup_${lane}_$original'),
    ];
    final localReadTags = [
      for (var port = 0; port < readTags.length; port++)
        addInput('readTag_$port', readTags[port], width: readTags[port].width),
    ];
    final localRestore = restore == null
        ? null
        : addPairInterface(restore, PairRole.consumer,
            uniquify: (original) => 'restore_$original');

    final busyActions = [
      for (var lane = 0; lane < localMarkBusy.length; lane++)
        Logic(name: '${name}_mark_busy_$lane'),
    ];
    final busyTags = [
      for (final update in localMarkBusy) cloneInterfacePayload(update.data),
    ];
    final writebackActions = [
      for (var lane = 0; lane < this.writebacks.length; lane++)
        Logic(name: '${name}_writeback_$lane'),
    ];
    final writebackData = [
      for (final writeback in this.writebacks)
        cloneTypedPayload(writeback.data),
    ];
    final wakeupTransfers = [
      for (var lane = 0; lane < this.wakeups.length; lane++)
        Logic(name: '${name}_wakeup_transfer_$lane'),
    ];
    final restoreAction =
        localRestore == null ? null : Logic(name: '${name}_restore');
    final restoreData =
        localRestore == null ? null : cloneInterfacePayload(localRestore.data);
    final wakeupEgress = ReadyValidEgressAttachmentPolicy<WakeupEvent<Logic>>(
      requiresRetention: false,
      coreGatesTransfer: true,
    );
    final core = PhysicalRegisterState<LogicType>(
      clk: localClk,
      reset: localReset,
      markBusy: busyActions,
      busyTags: busyTags,
      writebacks: writebackActions,
      writebackData: writebackData,
      readTags: localReadTags,
      capacity: capacity,
      valueWidth: valueWidth,
      wakeupValue: this.wakeups.isEmpty ? null : wakeupValue,
      wakeupTransfers: [
        for (var lane = 0; lane < wakeupTransfers.length; lane++)
          wakeupEgress.transferControl(wakeupTransfers[lane],
              name: 'wakeupTransfer$lane'),
      ],
      restore: restoreAction,
      restoreBusyResources: restoreData,
      writebackPredicate: writebackPredicate,
      writebackValue: writebackValue,
      // Only a custom factory needs the shell's port names.
      writePortFactory:
          identical(writePortFactory, _defaultPhysicalWritePortFactory)
              ? null
              : ({required valueWidth, required tagWidth, required name}) =>
                  writePortFactory(
                      valueWidth: valueWidth,
                      tagWidth: tagWidth,
                      name: name.replaceFirst(
                          '${this.name}_core_', '${this.name}_')),
      writePortConfigurer: writePortConfigurer,
      registerFileFunctor: registerFileFunctor,
      policyIdentity: policyIdentity,
      definitionNameOverride: definitionNameOverride == null
          ? null
          : '${definitionNameOverride}_Core',
      name: '${name}_core',
    );
    if (this.wakeups.any((wakeup) =>
        wakeup.data.tagWidth != core.tagWidth ||
        wakeup.data.data.width != valueWidth)) {
      throw ArgumentError(
          'Busy, writeback, wakeup, read, value, and tag geometry must match.');
    }
    scoreboard = core.scoreboard;
    registerFile = core.registerFile;
    readPorts = core.readPorts;

    // The core takes every busy update and restore, so those boundaries are
    // always ready.
    for (var lane = 0; lane < localMarkBusy.length; lane++) {
      ReadyValidIngressAttachmentPolicy<Logic>(
        supportsSameCycleReplacement: true,
        coreGatesAccept: true,
      ).attach(
        upstream: localMarkBusy[lane],
        canAccept: Const(1),
        accept: busyActions[lane],
        payload: busyTags[lane],
      );
    }
    for (var lane = 0; lane < this.writebacks.length; lane++) {
      ReadyValidIngressAttachmentPolicy<ExecutionWritebackEvent<LogicType>>(
        supportsSameCycleReplacement: true,
        coreGatesAccept: true,
      ).attach(
        upstream: this.writebacks[lane],
        canAccept: core.canWriteback[lane],
        accept: writebackActions[lane],
        payload: writebackData[lane],
      );
    }
    for (var lane = 0; lane < this.wakeups.length; lane++) {
      final offer = cloneTypedPayload(this.wakeups[lane].data);
      final result = core.wakeupData[lane];
      if (!rohdPayloadsCompatible([offer.data, result.data],
          allowRenamedClones: true)) {
        throw ArgumentError(
            'Wakeup lane $lane must match its extracted value payload.');
      }
      connectPackedPayload(offer.data, result.data.packed);
      offer.tag <= result.tag;
      offer.speculative <= result.speculative;
      wakeupEgress.attach(
        downstream: this.wakeups[lane],
        offerValid: core.wakeupValid[lane],
        payload: offer,
        transfer: wakeupTransfers[lane],
      );
    }
    if (localRestore != null) {
      ReadyValidIngressAttachmentPolicy<Logic>(
        supportsSameCycleReplacement: false,
        coreGatesAccept: true,
      ).attach(
        upstream: localRestore,
        canAccept: Const(1),
        accept: restoreAction!,
        payload: restoreData!,
      );
    }

    queryBusy = [
      for (var port = 0; port < localReadTags.length; port++)
        addOutput('queryBusy_$port')..gets(core.queryBusy[port]),
    ];
    readValues = [
      for (var port = 0; port < localReadTags.length; port++)
        addOutput('readValue_$port', width: valueWidth)
          ..gets(core.readValues[port]),
    ];
    addOutput('busyResources', width: capacity) <= core.busyResources;
    addOutput('suppressedWritebacks', width: this.writebacks.length) <=
        core.suppressedWritebacks;
  }
}
