// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// compacted_lane_retention_buffer.dart
// Implementation of compacted lane retention buffer.
//
// 2026 October 9
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Retains dense lanes while allowing independent per-lane consumption.
///
/// The output is continuously visible rather than ready/valid: a consumer
/// marks each currently valid lane consumed with the consumption mask.
/// Survivors keep
/// their relative order and compact toward lane zero on the next clock edge.
/// A complete refill packet is accepted only when it fits after those
/// same-cycle consumptions, then appends after the compacted survivors.
///
/// This fills the gap between packet-atomic `ReadyValidLaneCompactor` traffic
/// and lane-granular consumers such as multi-issue decode.
/// {@category Flow Control}
class CompactedLaneRetentionBuffer<LogicType extends Logic> extends Module {
  /// Number of retained physical lanes.
  final int laneCount;

  /// Dense lanes visible to the lane-granular consumer.
  late final CompactedLanes<LogicType> lanes;

  /// High while [lanes] contains at least one valid lane.
  Logic get occupied => output('occupied');

  /// Number of refill lanes that fit after the current consumption mask.
  Logic get available => output('available');

  /// Creates a lane-granular consume and packet-granular refill buffer.
  CompactedLaneRetentionBuffer({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<CompactedLanes<LogicType>> refill,
    required Logic consumeMask,
    super.name = 'compacted_lane_retention_buffer',
  })  : laneCount = refill.data.laneCount,
        super(
            definitionName: 'CompactedLaneRetentionBuffer_L'
                '${refill.data.laneCount}_W${refill.data.lanes.elementWidth}') {
    if (consumeMask.width != laneCount) {
      throw ArgumentError.value(
          consumeMask, 'consumeMask', 'Must contain one bit per lane.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    consumeMask = addInput('consumeMask', consumeMask, width: laneCount);
    final localRefill = addPairInterface(refill, PairRole.consumer,
        uniquify: (original) => 'refill_$original');
    lanes = addTypedOutput('lanes', refill.data.clone);
    final occupied = addOutput('occupied');
    final available = addOutput('available', width: lanes.validCount.width);

    final countWidth = lanes.validCount.width;
    final laneValid = <Logic>[
      for (var lane = 0; lane < laneCount; lane++)
        lanes.validCount.gt(lane).named('${name}_lane_${lane}_valid'),
    ];
    final retain = <Logic>[
      for (var lane = 0; lane < laneCount; lane++)
        (laneValid[lane] & ~consumeMask[lane]).named('${name}_retain_$lane'),
    ];
    final ranks = <Logic>[];
    Logic retainedCount = Const(0, width: countWidth);
    for (var lane = 0; lane < laneCount; lane++) {
      ranks.add(retainedCount);
      retainedCount = (retainedCount + retain[lane].zeroExtend(countWidth))
          .named('${name}_retained_count_$lane');
    }

    final availableAfterConsumption =
        (Const(laneCount, width: countWidth) - retainedCount)
            .named('${name}_available_after_consumption');
    available <= availableAfterConsumption;
    localRefill.ready <=
        localRefill.data.validCount
            .lte(availableAfterConsumption)
            .named('${name}_refill_fits');

    final nextLanes = <Logic>[];
    for (var destination = 0; destination < laneCount; destination++) {
      Logic selected = Const(0, width: lanes.lanes.elementWidth);
      for (var source = laneCount - 1; source >= 0; source--) {
        final select = retain[source] & ranks[source].eq(destination);
        selected = mux(select, lanes.lanes.arrayElements[source], selected);
      }
      for (var source = laneCount - 1; source >= 0; source--) {
        final destinationForRefill =
            retainedCount + Const(source, width: countWidth);
        final select = localRefill.accepted &
            localRefill.data.validCount.gt(source) &
            destinationForRefill.eq(destination);
        selected =
            mux(select, localRefill.data.lanes.arrayElements[source], selected);
      }
      nextLanes.add(selected.named('${name}_next_lane_$destination'));
    }
    final nextCount = (retainedCount +
            mux(localRefill.accepted, localRefill.data.validCount,
                Const(0, width: countWidth)))
        .named('${name}_next_count');

    occupied <= lanes.validCount.neq(0);
    Sequential(localClk, reset: localReset, resetValues: {
      lanes.validCount: 0,
      lanes.consumedMask: 0,
      for (final lane in lanes.lanes.arrayElements) lane: 0,
    }, [
      for (var lane = 0; lane < laneCount; lane++)
        lanes.lanes.arrayElements[lane] < nextLanes[lane],
      lanes.validCount < nextCount,
      lanes.consumedMask < consumeMask,
    ]);
  }
}
