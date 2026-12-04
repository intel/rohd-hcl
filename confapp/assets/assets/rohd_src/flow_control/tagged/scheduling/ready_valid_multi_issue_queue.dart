// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_multi_issue_queue.dart
// Ready/valid shell for the ordered multi-dispatch, multi-issue queue.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/lane_payloads.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/scheduling/multi_issue_queue_core.dart';
import 'package:rohd_hcl/src/flow_control/tagged/scheduling/ready_valid_issue_queue.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';
import 'package:rohd_hcl/src/memory/storage/register_file.dart';

String _multiIssueDefinitionName<OperationType extends Logic,
        OperandType extends Logic>(
    int capacity,
    ReadyValidInterface<
            CompactedLanes<ReservationStationEntry<OperationType, OperandType>>>
        dispatch,
    int issueLaneCount,
    int wakeupLaneCount,
    String selectionName,
    IssueAgeTrackingPolicy ageTrackingPolicy,
    bool scalarCompatibility,
    RegisterFileFunctor? storageImplementation,
    List<ReadyValidInterface<WakeupEvent<OperandType>>> wakeups,
    ReadyValidInterface<TagCancel> cancel,
    List<
            ReadyValidInterface<
                ReservationStationEntry<OperationType, OperandType>>>
        issues) {
  final entry = dispatch.data.lanes.arrayElements.first;
  return 'ReadyValidMultiIssueQueue_'
      'C${capacity}_D${dispatch.data.laneCount}_I${issueLaneCount}_'
      'O${entry.operandCount}_N${wakeupLaneCount}_W${entry.operation.width}_'
      'T${entry.tagWidth}_A${entry.ageWidth}_P${ageTrackingPolicy.name}_'
      '${selectionName}_'
      '${payloadShapesIdentity([
        dispatch.data,
        ...wakeups.map((port) => port.data.data),
        ...issues.map((port) => port.data),
        cancel.data
      ])}'
      '${scalarCompatibility ? '_Scalar' : ''}'
      '${storageImplementation == null ? '' : '_'}'
      '${storageImplementation?.identity ?? ''}';
}

/// Carries [source] into [destination], whose operation and operand data may
/// be packed bridges of the stored schema.
void _carryEntry<OperationType extends Logic, OperandType extends Logic>(
    ReservationStationEntry<OperationType, OperandType> destination,
    ReservationStationEntry<OperationType, OperandType> source) {
  connectPackedPayload(destination.operation, source.operation.packed);
  for (var index = 0; index < source.operandCount; index++) {
    final from = source.operands[index];
    final to = destination.operands[index];
    connectPackedPayload(to.data, from.data.packed);
    to.tag <= from.tag;
    to.ready <= from.ready;
    to.speculative <= from.speculative;
  }
  destination.destinationTag <= source.destinationTag;
  destination.destinationValid <= source.destinationValid;
  destination.age <= source.age;
}

/// Ready/valid dispatch, wakeup, cancellation, and issue for
/// [MultiIssueQueue].
///
/// A dense accepted [dispatch] bundle is inserted atomically into the lowest
/// available physical slots. Its lanes establish oldest-to-youngest order.
/// Independent [issues] select distinct eligible slots, with lower issue lanes
/// receiving first choice from the configured selection generator. Issue
/// offers are ready-and-valid rather than irrevocable because wakeup
/// invalidation and structural availability may change while stalled.
///
/// Accepted wakeups update every matching busy or speculative operand,
/// including operands dispatched in the same cycle. [cancellationMask]
/// atomically removes selected physical slots, while [cancel] retains the
/// valid-destination-tag cancellation contract of [ReadyValidIssueQueue].
/// Wakeups, invalidation, and both cancellations are always accepted.
/// {@category Flow Control}
class ReadyValidMultiIssueQueue<OperationType extends Logic,
        OperandType extends Logic> extends Module
    implements StateTransactionCapabilityProvider {
  /// Number of non-compacting reservation-station slots.
  final int capacity;

  /// Number of ordered dispatch lanes.
  final int dispatchLaneCount;

  /// Number of independent issue lanes.
  final int issueLaneCount;

  /// Number of source operands in each entry.
  final int operandCount;

  /// Number of independent wakeup lanes.
  final int wakeupLaneCount;

  /// Relative-age storage and default selection policy.
  final IssueAgeTrackingPolicy ageTrackingPolicy;

  /// Preserves the [ReadyValidIssueQueue] protocol and cancellation behavior.
  ///
  /// Requires one dispatch and issue lane. Dispatch may be ready-and-valid
  /// rather than irrevocable, and any accepted tag cancellation suppresses all
  /// issue eligibility, including cancellations that match no entry.
  final bool scalarCompatibility;

  @override
  StateTransactionCapabilities get stateTransactionCapabilities =>
      StateTransactionCapabilities.unsupported;

  /// Dense oldest-to-youngest dispatch bundle.
  late final ReadyValidInterface<
          CompactedLanes<ReservationStationEntry<OperationType, OperandType>>>
      dispatch;

  /// Independent producer wakeup streams.
  late final List<ReadyValidInterface<WakeupEvent<OperandType>>> wakeups;

  /// Stream revoking speculative operand readiness.
  late final ReadyValidInterface<WakeupInvalidation> invalidation;

  /// Stream canceling retained work by destination tag.
  late final ReadyValidInterface<TagCancel> cancel;

  /// Stream canceling retained work by physical-slot mask.
  late final ReadyValidInterface<Logic> cancellationMask;

  /// Independent oldest-eligible issue lanes.
  late final List<
      ReadyValidInterface<
          ReservationStationEntry<OperationType, OperandType>>> issues;

  /// Retained state for each physical slot.
  late final List<ReservationStationEntry<OperationType, OperandType>> entries;

  /// One occupied bit per physical slot.
  Logic get occupiedEntries => output('occupiedEntries');

  /// One issue-eligible vector per issue lane.
  late final List<Logic> eligibleEntries;

  /// One selected-slot vector per issue lane.
  late final List<Logic> issueSelections;

  /// One allocated-slot vector per dispatch lane.
  late final List<Logic> dispatchSelections;

  /// Number of retained entries.
  Logic get occupancy => output('occupancy');

  /// High when no entry is retained.
  Logic get empty => output('empty');

  /// High when every slot is retained and none is released this cycle.
  Logic get full => output('full');

  /// One bit per offered dispatch lane duplicating a retained or older tag.
  Logic get duplicateDispatchTags => output('duplicateDispatchTags');

  /// High when an accepted tag cancellation matches no retained entry.
  Logic get cancelMiss => output('cancelMiss');

  /// High when a tag cancellation matches multiple retained entries.
  Logic get multipleCancelMatches => output('multipleCancelMatches');

  /// Non-live bits requested by an accepted physical-slot cancellation.
  Logic get invalidCancellationMask => output('invalidCancellationMask');

  /// High when dependency wakeup lanes collide for a receptive operand.
  Logic get multipleMatchingWakeups => output('multipleMatchingWakeups');

  /// One bit per custom issue policy producing multiple selections.
  Logic get multipleIssueSelections => output('multipleIssueSelections');

  /// High when a valid dispatch count exceeds the configured lane count.
  Logic get invalidDispatchCount => output('invalidDispatchCount');

  /// Creates an ordered multi-dispatch reservation station.
  ///
  /// A custom [selectionGenerator] requires a distinct [selectionName].
  ReadyValidMultiIssueQueue(
      {required Logic clk,
      required Logic reset,
      required Logic quiesce,
      required ReadyValidInterface<
              CompactedLanes<
                  ReservationStationEntry<OperationType, OperandType>>>
          dispatch,
      required List<ReadyValidInterface<WakeupEvent<OperandType>>> wakeups,
      required ReadyValidInterface<WakeupInvalidation> invalidation,
      required ReadyValidInterface<TagCancel> cancel,
      required ReadyValidInterface<Logic> cancellationMask,
      required List<Logic> structuralReady,
      required List<
              ReadyValidInterface<
                  ReservationStationEntry<OperationType, OperandType>>>
          issues,
      required this.capacity,
      this.ageTrackingPolicy = IssueAgeTrackingPolicy.matrix,
      this.scalarCompatibility = false,
      IssueSelectionGenerator? selectionGenerator,
      String? selectionName,
      RegisterFileFunctor? storageImplementation,
      super.name = 'ready_valid_multi_issue_queue'})
      : dispatchLaneCount = dispatch.data.laneCount,
        issueLaneCount = issues.length,
        operandCount = dispatch.data.lanes.arrayElements.first.operandCount,
        wakeupLaneCount = wakeups.length,
        super(
            definitionName: _multiIssueDefinitionName(
                capacity,
                dispatch,
                issues.length,
                wakeups.length,
                MultiIssueQueue.resolveSelectionName(
                    ageTrackingPolicy, selectionGenerator, selectionName),
                ageTrackingPolicy,
                scalarCompatibility,
                storageImplementation,
                wakeups,
                cancel,
                issues)) {
    if (scalarCompatibility &&
        (dispatchLaneCount != 1 || issueLaneCount != 1)) {
      throw ArgumentError(
          'Scalar compatibility requires one dispatch and one issue lane.');
    }
    final offeredEntries = dispatch.data.lanes.arrayElements;
    final dispatchEntry = offeredEntries.first;
    if (issues.any((issue) =>
        issue.data.operandCount != operandCount ||
        issue.data.tagWidth != dispatchEntry.tagWidth ||
        issue.data.ageWidth != dispatchEntry.ageWidth ||
        issue.data.operation.width != dispatchEntry.operation.width ||
        issue.data.width != dispatchEntry.width)) {
      throw ArgumentError(
          'Dispatch and issue entry configurations must match.');
    }
    if (issues.any((issue) => offeredEntries.any((entry) =>
        !rohdPayloadsCompatible([issue.data.operation, entry.operation],
            ignoreConstantNames: true)))) {
      throw ArgumentError('Dispatch and issue operations must be compatible.');
    }
    for (var index = 0; index < operandCount; index++) {
      final sources = [
        for (final entry in offeredEntries) entry.operands[index].data,
        ...wakeups.map((port) => port.data.data),
      ];
      if (issues.any((issue) => sources.any((source) => !rohdPayloadsCompatible(
          [issue.data.operands[index].data, source],
          ignoreConstantNames: true)))) {
        throw ArgumentError('Operand and wakeup payloads must be compatible.');
      }
    }
    dispatch.requireProviderComposableWith(
        scalarCompatibility
            ? ReadyValidContract.readyAndValid
            : ReadyValidContract.irrevocable,
        consumerName: name);
    invalidation.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    cancel.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    cancellationMask.requireProviderComposableWith(
        ReadyValidContract.readyAndValid,
        consumerName: name);
    for (final wakeup in wakeups) {
      wakeup.requireProviderComposableWith(ReadyValidContract.readyAndValid,
          consumerName: name);
    }
    for (final issue in issues) {
      issue.requireConsumerComposableWith(ReadyValidContract.readyAndValid,
          providerName: name);
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localQuiesce = addInput('quiesce', quiesce);
    // The core checks the count and width of the structural-ready vectors.
    final localStructuralReady = [
      for (var lane = 0; lane < structuralReady.length; lane++)
        addInput('structuralReady$lane', structuralReady[lane],
            width: structuralReady[lane].width)
    ];
    this.dispatch = addPairInterface(dispatch, PairRole.consumer,
        uniquify: (original) => 'dispatch_$original');
    this.wakeups = [
      for (var lane = 0; lane < wakeupLaneCount; lane++)
        addPairInterface(wakeups[lane], PairRole.consumer,
            uniquify: (original) => 'wakeup_${lane}_$original')
    ];
    this.invalidation = addPairInterface(invalidation, PairRole.consumer,
        uniquify: (original) => 'invalidation_$original');
    this.cancel = addPairInterface(cancel, PairRole.consumer,
        uniquify: (original) => 'cancel_$original');
    this.cancellationMask = addPairInterface(
        cancellationMask, PairRole.consumer,
        uniquify: (original) => 'cancellation_mask_$original');
    this.issues = [
      for (var lane = 0; lane < issueLaneCount; lane++)
        addPairInterfaceFrom(
          ReadyValidInterface<
              ReservationStationEntry<OperationType, OperandType>>(
            issues[lane].data.cloneTyped(),
            contract: ReadyValidContract.readyAndValid,
          ),
          issues[lane],
          PairRole.provider,
          uniquify: (original) => 'issue_${lane}_$original',
        )
    ];

    // These streams are never refused, so the core has no condition for them.
    this.cancel.ready <= Const(1);
    this.cancellationMask.ready <= Const(1);
    this.invalidation.ready <= Const(1);
    for (final wakeup in this.wakeups) {
      wakeup.ready <= Const(1);
    }

    final dispatchAction = Logic(name: '${name}_dispatch');
    final dispatchData = cloneTypedPayload(this.dispatch.data);
    final issueActions = [
      for (var lane = 0; lane < issueLaneCount; lane++)
        Logic(name: '${name}_issue_$lane')
    ];
    final core = MultiIssueQueue<OperationType, OperandType>(
      clk: localClk,
      reset: localReset,
      quiesce: localQuiesce,
      dispatch: dispatchAction,
      dispatchData: dispatchData,
      wakeups: [for (final wakeup in this.wakeups) wakeup.accepted],
      wakeupData: [for (final wakeup in this.wakeups) wakeup.data],
      invalidate: this.invalidation.accepted,
      invalidationTag: this.invalidation.data.tag,
      cancel: this.cancel.accepted.named('${name}_cancel'),
      cancelTag: this.cancel.data.tag,
      cancelSlots:
          this.cancellationMask.accepted.named('${name}_cancellation_mask'),
      cancellationMask: this.cancellationMask.data,
      structuralReady: localStructuralReady,
      issues: issueActions,
      capacity: capacity,
      ageTrackingPolicy: ageTrackingPolicy,
      cancelSuppressesIssue: scalarCompatibility,
      selectionGenerator: selectionGenerator,
      selectionName: selectionName,
      storageImplementation: storageImplementation,
      name: '${name}_core',
    );
    ReadyValidIngressAttachmentPolicy<
        CompactedLanes<ReservationStationEntry<OperationType, OperandType>>>(
      supportsSameCycleReplacement: true,
      coreGatesAccept: true,
    ).attach(
      upstream: this.dispatch,
      canAccept: core.canDispatch,
      accept: dispatchAction,
      payload: dispatchData,
    );
    for (var lane = 0; lane < issueLaneCount; lane++) {
      final offer = cloneTypedPayload(this.issues[lane].data);
      _carryEntry(offer, core.issueEntries[lane]);
      ReadyValidEgressAttachmentPolicy<
          ReservationStationEntry<OperationType, OperandType>>(
        requiresRetention: false,
        coreGatesTransfer: true,
      ).attach(
        downstream: this.issues[lane],
        offerValid: core.issueValid[lane],
        payload: offer,
        transfer: issueActions[lane],
      );
    }

    entries = [
      for (var slot = 0; slot < capacity; slot++)
        addTypedPayloadOutput(this, 'entry$slot', dispatchEntry)
          ..gets(core.entries[slot])
    ];
    addOutput('occupiedEntries', width: capacity) <= core.occupiedEntries;
    eligibleEntries = [
      for (var lane = 0; lane < issueLaneCount; lane++)
        addOutput('eligibleEntries$lane', width: capacity)
          ..gets(core.eligibleEntries[lane])
    ];
    issueSelections = [
      for (var lane = 0; lane < issueLaneCount; lane++)
        addOutput('issueSelection$lane', width: capacity)
          ..gets(core.issueSelections[lane])
    ];
    dispatchSelections = [
      for (var lane = 0; lane < dispatchLaneCount; lane++)
        addOutput('dispatchSelection$lane', width: capacity)
          ..gets(core.dispatchSelections[lane])
    ];
    addOutput('occupancy', width: core.occupancy.width) <= core.occupancy;
    addOutput('empty') <= core.empty;
    addOutput('full') <= core.full;
    addOutput('duplicateDispatchTags', width: dispatchLaneCount) <=
        core.duplicateDispatchTags;
    addOutput('cancelMiss') <= core.cancelMiss;
    addOutput('multipleCancelMatches') <= core.multipleCancelMatches;
    addOutput('invalidCancellationMask', width: capacity) <=
        core.invalidCancellationMask;
    addOutput('multipleMatchingWakeups') <= core.multipleMatchingWakeups;
    addOutput('multipleIssueSelections', width: issueLaneCount) <=
        core.multipleIssueSelections;
    addOutput('invalidDispatchCount') <= core.invalidDispatchCount;
  }
}
