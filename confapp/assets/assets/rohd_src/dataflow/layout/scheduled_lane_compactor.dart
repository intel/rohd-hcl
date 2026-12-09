// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// scheduled_lane_compactor.dart
// Explicitly scheduled retention for stable lane compaction.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/layout/lane_compactor.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/lane_payloads.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Retains compacted lanes under explicit capture and release actions.
///
/// [capture] samples the combinational [LaneCompactor] result. [release]
/// discards the retained result. When both actions are asserted, the newly
/// captured result replaces the released result without an idle cycle. This
/// module has no ready/valid ownership semantics.
/// {@category Dataflow}
class ScheduledLaneCompactor<LogicType extends Logic> extends Module {
  /// Sparse lane input port sampled by [capture].
  late final MaskedLanes<LogicType> maskedLanes;

  /// Capture action input port.
  late final Logic capture;

  /// Release action input port.
  late final Logic release;

  /// Retained dense lane output port.
  late final CompactedLanes<LogicType> compactedLanes;

  /// High while [compactedLanes] contains a retained result.
  Logic get occupied => output('occupied');

  /// Number of physical input and output lanes.
  final int laneCount;

  /// Width used for [CompactedLanes.validCount].
  final int countWidth;

  /// Creates an explicitly scheduled lane compactor.
  ScheduledLaneCompactor({
    required Logic clk,
    required Logic reset,
    required MaskedLanes<LogicType> maskedLanes,
    required Logic capture,
    required Logic release,
    required this.countWidth,
    String name = 'scheduled_lane_compactor',
  })  : laneCount = maskedLanes.laneCount,
        super(
          definitionName: 'ScheduledLaneCompactor_L'
              '${maskedLanes.laneCount}_W${maskedLanes.lanes.elementWidth}_'
              'C${countWidth}_${payloadShapeIdentity(maskedLanes.lanes)}',
          name: name,
        ) {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    this.maskedLanes = addTypedInput('maskedLanes', maskedLanes);
    this.capture = addInput('capture', capture);
    this.release = addInput('releaseAction', release);
    compactedLanes = addTypedPayloadOutput(
      this,
      'compactedLanes',
      CompactedLanes<LogicType>(
        this.maskedLanes.lanes.cloneTyped(name: '${name}_retained_lanes'),
        countWidth: countWidth,
        name: '${name}_retained',
      ),
    );
    addOutput('occupied');

    final compactor = LaneCompactor<LogicType>(
      maskedLanes: this.maskedLanes,
      countWidth: countWidth,
      name: '${name}_datapath',
    );
    final nextOccupied = ((occupied & ~this.release) | this.capture)
        .named('${name}_next_occupied');

    Sequential(clk, reset: reset, resetValues: {
      occupied: 0,
      compactedLanes.validCount: 0,
      compactedLanes.consumedMask: 0,
      for (final lane in compactedLanes.lanes.arrayElements) lane: 0,
    }, [
      If(this.capture, then: [
        compactedLanes < compactor.compactedLanes,
      ]),
      occupied < nextOccupied,
    ]);
  }
}
