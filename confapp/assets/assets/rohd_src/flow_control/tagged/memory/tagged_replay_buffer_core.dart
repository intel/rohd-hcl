// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_replay_buffer_core.dart
// Protocol-neutral storage and actions for tagged replay.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Retains one replay per tag until taken or canceled.
///
/// The parent selects the offered entry with `selectedTag`. Asserting
/// `dequeue` takes [selectedReplay] only while [outputValid] is high.
/// The offer is not retained independently of selection or cancellation.
///
/// Asserting `enqueue` stores `enqueueData` only while [canEnqueue] is
/// high. Admission is per tag and depends combinationally on `dequeue`
/// and `cancel` of `cancelTag`: either action can free the offered tag on
/// the same edge.
/// A same-tag cancellation takes precedence over storage, so a replay
/// admitted on that edge is discarded. Cancellation does not suppress a
/// transfer of an already eligible entry on that edge.
///
/// A newly stored entry becomes eligible after [backoffCycles] complete
/// cycles. Synchronous `reset` empties all entries.
/// {@category Flow Control}
class TaggedReplayBuffer<LogicType extends Logic> extends Module {
  /// Number of directly indexed replay entries.
  final int tagCount;

  /// Number of complete cycles before a stored replay is eligible.
  final int backoffCycles;

  /// High when the offered enqueue tag can be admitted.
  Logic get canEnqueue => output('canEnqueue');

  /// High when the selected tag has an eligible replay.
  Logic get outputValid => output('outputValid');

  /// Currently selected replay, meaningful while [outputValid] is high.
  late final TaggedReplay<LogicType> selectedReplay;

  /// One occupancy bit per tag.
  Logic get occupiedTags => output('occupiedTags');

  /// One currently eligible bit per tag.
  Logic get eligibleTags => output('eligibleTags');

  /// Number of retained replay entries.
  Logic get occupancy => output('occupancy');

  /// High when no replay is retained.
  Logic get empty => output('empty');

  /// High when `enqueue` offers a tag outside the configured domain.
  Logic get invalidReplayTag => output('invalidReplayTag');

  /// High when the selected tag is outside the configured domain.
  Logic get invalidSelectedTag => output('invalidSelectedTag');

  /// High when a cancellation tag is outside the configured domain.
  Logic get invalidCancelTag => output('invalidCancelTag');

  /// High when an in-range cancellation has no retained replay.
  Logic get cancelMiss => output('cancelMiss');

  /// Creates replay storage with explicit enqueue, dequeue, and cancel actions.
  TaggedReplayBuffer({
    required Logic clk,
    required Logic reset,
    required Logic enqueue,
    required TaggedReplay<LogicType> enqueueData,
    required Logic dequeue,
    required Logic selectedTag,
    required Logic cancel,
    required Logic cancelTag,
    required this.tagCount,
    this.backoffCycles = 0,
    super.name = 'tagged_replay_buffer',
  }) : super(
          definitionName: 'TaggedReplayBuffer_T${tagCount}_B${backoffCycles}_'
              '${payloadShapeIdentity(enqueueData)}',
        ) {
    if (tagCount < 1) {
      throw ArgumentError.value(tagCount, 'tagCount', 'Must be positive.');
    }
    if (backoffCycles < 0) {
      throw ArgumentError.value(
          backoffCycles, 'backoffCycles', 'Must not be negative.');
    }
    final tagWidth = enqueueData.tagWidth;
    if (tagWidth < max(1, tagCount.log2Ceil) ||
        cancelTag.width != tagWidth ||
        selectedTag.width != tagWidth) {
      throw ArgumentError('Replay, cancellation, and selection tags must '
          'match and represent every replay entry.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localEnqueue = addInput('enqueue', enqueue);
    final localEnqueueData = addTypedInput('enqueueData', enqueueData);
    final localDequeue = addInput('dequeue', dequeue);
    final localSelectedTag =
        addInput('selectedTag', selectedTag, width: tagWidth);
    final localCancel = addInput('cancel', cancel);
    final localCancelTag = addInput('cancelTag', cancelTag, width: tagWidth);
    selectedReplay =
        addTypedPayloadOutput(this, 'selectedReplay', localEnqueueData);

    final capacityFillsTagSpace = tagCount == (1 << tagWidth);
    Logic inRange(Logic tag, String operation) => capacityFillsTagSpace
        ? Const(1)
        : tag
            .lt(Const(tagCount, width: tagWidth))
            .named('${name}_${operation}_in_range');
    final replayInRange = inRange(localEnqueueData.tag, 'replay');
    final selectedInRange = inRange(localSelectedTag, 'selected');
    final cancelInRange = inRange(localCancelTag, 'cancel');
    final replayMatches = [
      for (var tag = 0; tag < tagCount; tag++)
        localEnqueueData.tag.eq(tag).named('${name}_replay_matches_$tag')
    ];
    final selectedMatches = [
      for (var tag = 0; tag < tagCount; tag++)
        localSelectedTag.eq(tag).named('${name}_selected_matches_$tag')
    ];
    final cancelMatches = [
      for (var tag = 0; tag < tagCount; tag++)
        localCancelTag.eq(tag).named('${name}_cancel_matches_$tag')
    ];
    final occupied = [
      for (var tag = 0; tag < tagCount; tag++)
        Logic(name: '${name}_occupied_$tag')
    ];
    final entryData = [
      for (var tag = 0; tag < tagCount; tag++)
        localEnqueueData.data.cloneTyped(name: '${name}_data_$tag')
    ];
    final entryReasons = [
      for (var tag = 0; tag < tagCount; tag++)
        Logic(name: '${name}_reason_$tag', width: localEnqueueData.reasonWidth)
    ];
    final backoffWidth = max(1, (backoffCycles + 1).log2Ceil);
    final remainingBackoff = [
      for (var tag = 0; tag < tagCount; tag++)
        Logic(name: '${name}_backoff_$tag', width: backoffWidth)
    ];
    final eligible = [
      for (var tag = 0; tag < tagCount; tag++)
        (occupied[tag] & remainingBackoff[tag].eq(0))
            .named('${name}_eligible_$tag')
    ];

    var selectedEligible = eligible.last;
    Logic selectedData = entryData.last;
    var selectedReason = entryReasons.last;
    var incomingOccupied = occupied.last;
    var canceledOccupied = occupied.last;
    for (var tag = tagCount - 2; tag >= 0; tag--) {
      selectedEligible =
          mux(selectedMatches[tag], eligible[tag], selectedEligible)
              .named('${name}_selected_eligible_$tag');
      selectedData = mux(selectedMatches[tag], entryData[tag], selectedData)
          .named('${name}_selected_data_$tag');
      selectedReason =
          mux(selectedMatches[tag], entryReasons[tag], selectedReason)
              .named('${name}_selected_reason_$tag');
      incomingOccupied =
          mux(replayMatches[tag], occupied[tag], incomingOccupied)
              .named('${name}_incoming_occupied_$tag');
      canceledOccupied =
          mux(cancelMatches[tag], occupied[tag], canceledOccupied)
              .named('${name}_canceled_occupied_$tag');
    }
    addOutput('outputValid') <= selectedInRange & selectedEligible;
    final selectedAccepted =
        (localDequeue & outputValid).named('${name}_selected_accepted');
    final removesIncoming =
        ((selectedAccepted & localSelectedTag.eq(localEnqueueData.tag)) |
                (localCancel &
                    cancelInRange &
                    localCancelTag.eq(localEnqueueData.tag)))
            .named('${name}_removes_incoming');

    addOutput('canEnqueue') <=
        replayInRange & (~incomingOccupied | removesIncoming);
    selectedReplay.data <= selectedData;
    selectedReplay.tag <= localSelectedTag;
    selectedReplay.reason <= selectedReason;
    final occupancyWidth = max(1, (tagCount + 1).log2Ceil);
    addOutput('occupiedTags', width: tagCount) <= occupied.rconcat();
    addOutput('eligibleTags', width: tagCount) <= eligible.rconcat();
    addOutput('occupancy', width: occupancyWidth) <=
        occupied
            .map((bit) => bit.zeroExtend(occupancyWidth))
            .reduce((left, right) => left + right)
            .named('${name}_occupancy_sum');
    addOutput('empty') <= ~occupied.rconcat().or();
    addOutput('invalidReplayTag') <= localEnqueue & ~replayInRange;
    addOutput('invalidSelectedTag') <= ~selectedInRange;
    addOutput('invalidCancelTag') <= localCancel & ~cancelInRange;
    addOutput('cancelMiss') <= localCancel & cancelInRange & ~canceledOccupied;

    final acceptedReplay =
        (localEnqueue & canEnqueue).named('${name}_replay_accepted');
    Sequential(localClk, reset: localReset, resetValues: {
      for (final bit in occupied) bit: 0,
      for (final data in entryData) data: 0,
      for (final reason in entryReasons) reason: 0,
      for (final delay in remainingBackoff) delay: 0,
    }, [
      for (var tag = 0; tag < tagCount; tag++)
        If.block([
          Iff(localCancel & cancelMatches[tag], [
            occupied[tag] < 0,
            remainingBackoff[tag] < 0,
          ]),
          ElseIf(acceptedReplay & replayMatches[tag], [
            occupied[tag] < 1,
            entryData[tag] < localEnqueueData.data,
            entryReasons[tag] < localEnqueueData.reason,
            remainingBackoff[tag] < Const(backoffCycles, width: backoffWidth),
          ]),
          ElseIf(selectedAccepted & selectedMatches[tag], [
            occupied[tag] < 0,
            remainingBackoff[tag] < 0,
          ]),
          ElseIf(occupied[tag] & remainingBackoff[tag].neq(0), [
            remainingBackoff[tag] <
                remainingBackoff[tag] - Const(1, width: backoffWidth),
          ]),
          Else([]),
        ]),
    ]);
  }
}
