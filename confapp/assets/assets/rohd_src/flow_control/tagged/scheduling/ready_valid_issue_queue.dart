// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_issue_queue.dart
// Oldest-ready non-compacting reservation-station queue.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Generates a one-hot issue selection from eligibility and relative age.
///
/// The returned vector must contain one bit per queue entry. [ages] carries the
/// virtual age stored in each entry; [olderThan] carries the internal matrix.
typedef IssueSelectionGenerator = Logic Function(
    {required Logic eligible,
    required Logic olderThan,
    required List<Logic> ages,
    required String name});

/// Storage policy used to establish relative age inside an issue queue.
enum IssueAgeTrackingPolicy {
  /// Maintain a physical-slot pairwise age matrix.
  matrix,

  /// Compare caller-supplied wrapping virtual ages without matrix state.
  wrapping
}

/// Selects the oldest eligible entry using the supplied age matrix.
Logic oldestMatrixIssueSelection(
        {required Logic eligible,
        required Logic olderThan,
        required List<Logic> ages,
        required String name}) =>
    AgeMatrixSelector(
            eligible: eligible, olderThan: olderThan, name: '${name}_oldest')
        .selectedOneHot;

/// Selects the oldest eligible entry using caller-supplied wrapping ages.
///
/// Queue capacity is the maximum live-age bound and must fit in less than half
/// the encoded age space.
Logic oldestWrappingAgeIssueSelection(
        {required Logic eligible,
        required Logic olderThan,
        required List<Logic> ages,
        required String name}) =>
    WrappingAgeSelector(
            eligible: eligible,
            ages: ages,
            maximumLiveEntries: eligible.width,
            name: '${name}_oldest_wrapping')
        .selectedOneHot;

/// Stores reservation-station entries and issues the oldest ready operation.
///
/// Dispatch selects the lowest available physical slot. The internal age
/// matrix makes issue order independent of that slot. All dependency operands
/// must be ready and the corresponding structural-ready bit must be high
/// before an entry is eligible.
///
/// Accepted wakeups update every matching busy or speculative operand,
/// including operands dispatched in the same cycle. Confirmed wakeups take
/// priority over speculative wakeups; otherwise the lowest wakeup lane wins.
/// Accepted invalidation rebusies matching speculative operands. Cancellation
/// suppresses issue for its cycle and removes every matching valid destination
/// tag. Destination-less work remains independently identifiable through its
/// operation payload and physical slot.
///
/// The issue boundary is ready-and-valid rather than irrevocable because
/// wakeup invalidation or structural availability may change eligibility while
/// stalled. Add a registered ready/valid stage when stable stalled offers are
/// required.
///
/// This scalar facade uses [ReadyValidMultiIssueQueue] with its explicit
/// single-lane compatibility mode; it adds no storage or cycle of latency.
/// {@category Flow Control}
class ReadyValidIssueQueue<OperationType extends Logic,
    OperandType extends Logic> extends Module {
  /// Number of non-compacting reservation-station slots.
  final int capacity;

  /// Number of source operands in each entry.
  final int operandCount;

  /// Number of independent wakeup lanes.
  final int wakeupLaneCount;

  /// Stream dispatching work into the queue.
  late final ReadyValidInterface<
      ReservationStationEntry<OperationType, OperandType>> dispatch;

  /// Independent producer wakeup streams.
  late final List<ReadyValidInterface<WakeupEvent<OperandType>>> wakeups;

  /// Stream revoking speculative operand readiness.
  late final ReadyValidInterface<WakeupInvalidation> invalidation;

  /// Stream canceling work by destination tag.
  late final ReadyValidInterface<TagCancel> cancel;

  /// Oldest eligible operation offered for issue.
  late final ReadyValidInterface<
      ReservationStationEntry<OperationType, OperandType>> issue;

  /// Retained state for each physical slot.
  late final List<ReservationStationEntry<OperationType, OperandType>> entries;

  /// One occupied bit per physical slot.
  Logic get occupiedEntries => output('occupiedEntries');

  /// One issue-eligible bit per physical slot.
  Logic get eligibleEntries => output('eligibleEntries');

  /// Number of retained entries.
  Logic get occupancy => output('occupancy');

  /// High when no entry is retained.
  Logic get empty => output('empty');

  /// High when every entry is retained and none is issuing or canceled.
  Logic get full => output('full');

  /// High while a valid dispatch duplicates a retained destination tag.
  Logic get duplicateDispatchTag => output('duplicateDispatchTag');

  /// High when an accepted cancellation matches no retained entry.
  Logic get cancelMiss => output('cancelMiss');

  /// High when a cancellation matches multiple retained entries.
  Logic get multipleCancelMatches => output('multipleCancelMatches');

  /// High when dependency wakeup lanes collide for any receptive operand.
  Logic get multipleMatchingWakeups => output('multipleMatchingWakeups');

  /// High when a custom selection policy produces multiple issue grants.
  Logic get multipleIssueSelections => output('multipleIssueSelections');

  /// Creates an oldest-ready non-compacting issue queue.
  ///
  /// A custom [selectionGenerator] requires a distinct [selectionName].
  ReadyValidIssueQueue({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<
            ReservationStationEntry<OperationType, OperandType>>
        dispatch,
    required List<ReadyValidInterface<WakeupEvent<OperandType>>> wakeups,
    required ReadyValidInterface<WakeupInvalidation> invalidation,
    required ReadyValidInterface<TagCancel> cancel,
    required Logic structuralReady,
    required ReadyValidInterface<
            ReservationStationEntry<OperationType, OperandType>>
        issue,
    required this.capacity,
    IssueSelectionGenerator selectionGenerator = oldestMatrixIssueSelection,
    String? selectionName,
    super.name = 'ready_valid_issue_queue',
  })  : operandCount = dispatch.data.operandCount,
        wakeupLaneCount = wakeups.length,
        super(
          definitionName: 'ReadyValidIssueQueue_'
              'C${capacity}_O${dispatch.data.operandCount}_'
              'N${wakeups.length}_W${dispatch.data.operation.width}_'
              'T${dispatch.data.tagWidth}_A${dispatch.data.ageWidth}_'
              '${MultiIssueQueue.resolveSelectionName(
            IssueAgeTrackingPolicy.matrix,
            selectionGenerator,
            selectionName,
          )}_'
              '${payloadShapesIdentity([
                dispatch.data,
                ...wakeups.map((port) => port.data),
                issue.data,
                cancel.data
              ])}',
        ) {
    if (capacity < 1) {
      throw ArgumentError.value(capacity, 'capacity', 'Must be positive.');
    }
    if (wakeupLaneCount < 1) {
      throw ArgumentError.value(
          wakeups, 'wakeups', 'Must contain at least one wakeup lane.');
    }
    if (structuralReady.width != capacity) {
      throw ArgumentError.value(structuralReady, 'structuralReady',
          'Must contain one bit per issue entry.');
    }
    if (issue.data.operandCount != operandCount ||
        issue.data.tagWidth != dispatch.data.tagWidth ||
        issue.data.ageWidth != dispatch.data.ageWidth ||
        issue.data.operation.width != dispatch.data.operation.width ||
        issue.data.width != dispatch.data.width) {
      throw ArgumentError(
          'Dispatch and issue entry configurations must match.');
    }
    if (cancel.data.tagWidth != dispatch.data.tagWidth ||
        invalidation.data.tagWidth != dispatch.data.tagWidth) {
      throw ArgumentError(
          'Cancellation, invalidation, and entry tag widths must match.');
    }
    for (final wakeup in wakeups) {
      if (wakeup.data.tagWidth != dispatch.data.tagWidth ||
          (operandCount > 0 &&
              wakeup.data.data.width !=
                  dispatch.data.operands.first.data.width)) {
        throw ArgumentError(
            'Wakeup tag and operand data widths must match each entry.');
      }
    }
    dispatch.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    invalidation.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    cancel.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    for (final wakeup in wakeups) {
      wakeup.requireProviderComposableWith(ReadyValidContract.readyAndValid,
          consumerName: name);
    }
    issue.requireConsumerComposableWith(ReadyValidContract.readyAndValid,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localStructuralReady =
        addInput('structuralReady', structuralReady, width: capacity);
    this.dispatch = addPairInterface(dispatch, PairRole.consumer,
        uniquify: (original) => 'dispatch_$original');
    this.wakeups = [
      for (var lane = 0; lane < wakeups.length; lane++)
        addPairInterface(wakeups[lane], PairRole.consumer,
            uniquify: (original) => 'wakeup_${lane}_$original')
    ];
    this.invalidation = addPairInterface(invalidation, PairRole.consumer,
        uniquify: (original) => 'invalidation_$original');
    this.cancel = addPairInterface(cancel, PairRole.consumer,
        uniquify: (original) => 'cancel_$original');
    this.issue = addPairInterfaceFrom(
      ReadyValidInterface<ReservationStationEntry<OperationType, OperandType>>(
        issue.data.cloneTyped(),
        contract: ReadyValidContract.readyAndValid,
      ),
      issue,
      PairRole.provider,
      uniquify: (original) => 'issue_$original',
    );
    entries = [
      for (var slot = 0; slot < capacity; slot++)
        addTypedPayloadOutput(this, 'entry$slot', this.dispatch.data)
    ];
    addOutput('occupiedEntries', width: capacity);
    addOutput('eligibleEntries', width: capacity);
    final occupancyWidth = max(1, (capacity + 1).log2Ceil);
    addOutput('occupancy', width: occupancyWidth);
    addOutput('empty');
    addOutput('full');
    addOutput('duplicateDispatchTag');
    addOutput('cancelMiss');
    addOutput('multipleCancelMatches');
    addOutput('multipleMatchingWakeups');
    addOutput('multipleIssueSelections');

    final bundle = ReadyAndValidInterface(CompactedLanes(
      TypedLogicArray<ReservationStationEntry<OperationType, OperandType>,
              LogicValue>([1], this.dispatch.data.cloneTyped,
          name: '${name}_dispatch_entries'),
      countWidth: 1,
      name: '${name}_dispatch_bundle',
    ));
    bundle.valid <= this.dispatch.valid;
    bundle.data.lanes.arrayElements.single <= this.dispatch.data;
    bundle.data.validCount <= Const(1);
    bundle.data.consumedMask <= Const(1);
    this.dispatch.ready <= bundle.ready;
    final cancellationMask = ReadyAndValidInterface(Logic(width: capacity));
    cancellationMask.valid <= Const(0);
    cancellationMask.data <= Const(0, width: capacity);
    final queue = ReadyValidMultiIssueQueue(
      clk: localClk,
      reset: localReset,
      quiesce: Const(0),
      dispatch: bundle,
      wakeups: this.wakeups,
      invalidation: this.invalidation,
      cancel: this.cancel,
      cancellationMask: cancellationMask,
      structuralReady: [localStructuralReady],
      issues: [this.issue],
      capacity: capacity,
      scalarCompatibility: true,
      selectionGenerator: selectionGenerator,
      selectionName: selectionName,
      name: '${name}_queue',
    );
    for (var slot = 0; slot < capacity; slot++) {
      entries[slot] <= queue.entries[slot];
    }
    occupiedEntries <= queue.occupiedEntries;
    eligibleEntries <= queue.eligibleEntries.single;
    occupancy <= queue.occupancy;
    empty <= queue.empty;
    full <= queue.full;
    duplicateDispatchTag <= this.dispatch.valid & queue.duplicateDispatchTags;
    cancelMiss <= queue.cancelMiss;
    multipleCancelMatches <= queue.multipleCancelMatches;
    multipleIssueSelections <= queue.multipleIssueSelections;
    multipleMatchingWakeups <= queue.multipleMatchingWakeups;
  }
}
