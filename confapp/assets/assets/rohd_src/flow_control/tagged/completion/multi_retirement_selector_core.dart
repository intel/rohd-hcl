// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_retirement_selector_core.dart
// Protocol-neutral capture of the oldest contiguous retirement prefix.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/lane_payloads.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Selects and retains the largest oldest-ready retirement prefix.
///
/// `headWindow` presents dense oldest-to-youngest order tags. Bit `n` of
/// `completionValid` and entry `n` of `completionData` describe the
/// completion of order lane `n`. Bit `n` of `retirementAllowed` is a policy
/// sideband that may stop the prefix at an exception, serialization point,
/// or other parent-defined boundary. The proposed prefix is the longest run
/// of lanes, starting at lane zero, that hold a valid head tag, are
/// complete, and are allowed. [proposedCount] and [proposedMask] observe it
/// combinationally in every cycle, whether or not it can be captured.
///
/// While no bundle is retained and `quiesce` is low, a non-empty proposed
/// prefix is captured on the clock edge and offered from the next cycle as
/// [retirement] with [retirementValid]. Capture needs no action. A retained
/// bundle does not change while it waits, whatever the inputs do. Tags and
/// completion data outside the captured prefix have all-zero packed bits.
///
/// The parent owns one action: `retire` takes the retained bundle while
/// [retirementValid] is high, and is ignored while it is low. The edge that
/// takes a bundle never captures its replacement, so the parent has one
/// cycle to apply the order-window and completion-state release before the
/// next prefix is proposed for capture.
///
/// `quiesce` blocks new captures but neither revokes a retained bundle nor
/// blocks `retire`; [quiesced] is high once `quiesce` is requested and
/// nothing is retained. Synchronous `reset` discards a retained bundle.
///
/// [retirementValid] and [retirement] come from registered state alone.
/// [proposedCount] and [proposedMask] depend combinationally on the head
/// count, `completionValid`, and `retirementAllowed`, but on neither
/// `quiesce` nor `retire`.
///
/// `ReadyValidMultiRetirementSelector` attaches this core to a ready/valid
/// boundary.
/// {@category Flow Control}
class MultiRetirementSelector<LogicType extends Logic> extends Module {
  /// Number of head and retirement lanes.
  final int laneCount;

  /// Width of order and retirement tags.
  final int tagWidth;

  /// Largest currently capturable prefix count.
  Logic get proposedCount => output('proposedCount');

  /// One bit per currently capturable prefix lane.
  Logic get proposedMask => output('proposedMask');

  /// High while [retirement] is retained and awaits `retire`.
  Logic get retirementValid => output('retirementValid');

  /// Retained dense oldest-to-youngest bundle, meaningful while
  /// [retirementValid] is high.
  late final CompactedLanes<Tagged<LogicType>> retirement;

  /// High when `quiesce` is requested and no bundle remains retained.
  Logic get quiesced => output('quiesced');

  /// Creates a contiguous-prefix retirement selector driven by a `retire`
  /// action.
  ///
  /// Only the declared shape of [retirementSchema] is used: the retained
  /// bundle and [retirement] are clones of it.
  MultiRetirementSelector({
    required Logic clk,
    required Logic reset,
    required Logic quiesce,
    required CompactedLanes<Logic> headWindow,
    required Logic completionValid,
    required List<LogicType> completionData,
    required Logic retirementAllowed,
    required CompactedLanes<Tagged<LogicType>> retirementSchema,
    required Logic retire,
    super.name = 'multi_retirement_selector',
  })  : laneCount = headWindow.laneCount,
        tagWidth = headWindow.lanes.elementWidth,
        super(
          definitionName: 'MultiRetirementSelector_L${headWindow.laneCount}_'
              'T${headWindow.lanes.elementWidth}_'
              'W${completionData.isEmpty ? 0 : completionData.first.width}_'
              '${payloadShapesIdentity([
                headWindow,
                ...completionData,
                retirementSchema
              ])}',
        ) {
    if (laneCount < 1 ||
        completionValid.width != laneCount ||
        retirementAllowed.width != laneCount ||
        completionData.length != laneCount ||
        completionData.isEmpty ||
        completionData.any(
            (completion) => completion.width != completionData.first.width) ||
        retirementSchema.laneCount != laneCount ||
        retirementSchema.countWidth != headWindow.countWidth ||
        retirementSchema.lanes.arrayElements.any((lane) =>
            lane.tagWidth != tagWidth ||
            lane.data.width != completionData.first.width)) {
      throw ArgumentError(
          'Head, completion, policy, and output lane shapes must match.');
    }
    for (var lane = 0; lane < laneCount; lane++) {
      if (!rohdPayloadsCompatible([
        completionData[lane],
        retirementSchema.lanes.arrayElements[lane].data
      ], ignoreConstantNames: true)) {
        throw ArgumentError('Corresponding completion payloads must match.');
      }
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localQuiesce = addInput('quiesce', quiesce);
    final localHeadWindow = addTypedInput('headWindow', headWindow);
    final localCompletionValid = addInput('completionValid', completionValid,
        width: completionValid.width);
    final localCompletionData = [
      for (var lane = 0; lane < laneCount; lane++)
        addTypedInput('completionData$lane', completionData[lane])
    ];
    final localRetirementAllowed = addInput(
        'retirementAllowed', retirementAllowed,
        width: retirementAllowed.width);
    final localRetire = addInput('retire', retire);
    addOutput('proposedCount', width: headWindow.countWidth);
    addOutput('proposedMask', width: laneCount);
    addOutput('retirementValid');
    addOutput('quiesced');

    final prefixBits = <Logic>[];
    Logic prefixContinues = Const(1);
    Logic prefixCount = Const(0, width: headWindow.countWidth);
    for (var lane = 0; lane < laneCount; lane++) {
      final headValid = localHeadWindow.validCount
          .gt(Const(lane, width: localHeadWindow.validCount.width));
      final selected = (prefixContinues &
              headValid &
              localCompletionValid[lane] &
              localRetirementAllowed[lane])
          .named('${name}_prefix_lane_$lane');
      prefixBits.add(selected);
      prefixCount = (prefixCount + selected.zeroExtend(prefixCount.width))
          .named('${name}_prefix_count_through_$lane');
      prefixContinues = selected;
    }
    final prefixMask = prefixBits.rconcat();
    proposedCount <= prefixCount;
    proposedMask <= prefixMask;

    final proposedBundle =
        cloneTypedPayload(retirementSchema, name: '${name}_proposed_bundle');
    final proposedLanes = proposedBundle.lanes.arrayElements;
    for (var lane = 0; lane < laneCount; lane++) {
      final completion = localCompletionData[lane];
      connectPackedPayload(
          proposedLanes[lane].data,
          mux(prefixBits[lane], completion.packed,
              Const(0, width: completion.width)));
      proposedLanes[lane].tag <=
          mux(prefixBits[lane], localHeadWindow.lanes.arrayElements[lane],
              Const(0, width: tagWidth));
    }
    proposedBundle.validCount <= prefixCount;
    proposedBundle.consumedMask <= prefixMask;

    final retainedBundle =
        cloneTypedPayload(retirementSchema, name: '${name}_retained_bundle');
    final capture = (~retirementValid & ~localQuiesce & prefixCount.neq(0))
        .named('${name}_capture');
    final retired = (localRetire & retirementValid).named('${name}_retired');
    retirement = addTypedPayloadOutput(this, 'retirement', retirementSchema)
      ..gets(retainedBundle);
    quiesced <= localQuiesce & ~retirementValid;

    Sequential(localClk, reset: localReset, resetValues: {
      retirementValid: 0,
      retainedBundle: 0
    }, [
      If(capture, then: [retirementValid < 1, retainedBundle < proposedBundle]),
      If(retired, then: [retirementValid < 0])
    ]);
  }
}
