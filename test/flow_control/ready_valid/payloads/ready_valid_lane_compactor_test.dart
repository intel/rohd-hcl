// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_lane_compactor_test.dart
// Tests stable ready/valid lane compaction.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

TypedLogicArray<Logic, LogicValue> _lanes(String name) =>
    TypedLogicArray<Logic, LogicValue>(
        [5], ({name}) => Logic(name: name, width: 8),
        name: name);

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('packs valid lanes in order and retains output while stalled', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyAndValidInterface<MaskedLanes<Logic>>(
        MaskedLanes(_lanes('input_lanes'), Logic(width: 5)));
    final downstream = IrrevocableReadyValidInterface<CompactedLanes<Logic>>(
        CompactedLanes(_lanes('output_lanes'), countWidth: 3));
    final compactor = ReadyValidLaneCompactor<Logic>(
        clk: clk, reset: reset, upstream: upstream, downstream: downstream);
    await compactor.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    upstream.data.validMask.inject(0);
    downstream.ready.inject(0);
    for (final lane in upstream.data.lanes.arrayElements) {
      lane.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    for (var lane = 0; lane < 5; lane++) {
      upstream.data.lanes.arrayElements[lane].inject(0x10 + lane);
    }
    upstream.data.validMask.inject(0x16);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.validCount.value.toInt(), 3);
    expect(downstream.data.consumedMask.value.toInt(), 0x16);
    expect(
        downstream.data.lanes.arrayElements
            .map((lane) => lane.value.toInt())
            .toList(),
        [0x11, 0x12, 0x14, 0, 0]);

    upstream.data.validMask.inject(0x01);
    upstream.data.lanes.arrayElements[0].inject(0xaa);
    await clk.nextPosedge;
    expect(downstream.data.validCount.value.toInt(), 3);
    expect(downstream.data.consumedMask.value.toInt(), 0x16);
    expect(
        downstream.data.lanes.arrayElements
            .map((lane) => lane.value.toInt())
            .toList(),
        [0x11, 0x12, 0x14, 0, 0]);

    downstream.ready.inject(1);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.validCount.value.toInt(), 1);
    expect(downstream.data.consumedMask.value.toInt(), 0x01);
    expect(downstream.data.lanes.arrayElements.first.value.toInt(), 0xaa);
    await Simulator.endSimulation();
  });

  test('preserves a stalled frame terminal marker with compacted lanes',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyAndValidInterface<Frame<MaskedLanes<Logic>>>(
        Frame(MaskedLanes(_lanes('framed_input_lanes'), Logic(width: 5))));
    final downstream =
        IrrevocableReadyValidInterface<Frame<CompactedLanes<Logic>>>(Frame(
      CompactedLanes(_lanes('framed_output_lanes'), countWidth: 3),
    ));
    final compactor = ReadyValidFramedLaneCompactor<Logic>(
        clk: clk, reset: reset, upstream: upstream, downstream: downstream);
    await compactor.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    upstream.data.last.inject(0);
    upstream.data.data.validMask.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    for (var lane = 0; lane < 5; lane++) {
      upstream.data.data.lanes.arrayElements[lane].inject(0x20 + lane);
    }
    upstream.data.data.validMask.inject(0x15);
    upstream.data.last.inject(1);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    upstream.data.last.inject(0);
    upstream.data.data.validMask.inject(0x01);
    upstream.data.data.lanes.arrayElements.first.inject(0xff);

    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.last.value, LogicValue.one);
    expect(downstream.data.data.validCount.value.toInt(), 3);
    expect(downstream.data.data.consumedMask.value.toInt(), 0x15);
    expect(
        downstream.data.data.lanes.arrayElements
            .map((lane) => lane.value.toInt())
            .toList(),
        [0x20, 0x22, 0x24, 0, 0]);

    await clk.nextPosedge;
    expect(downstream.data.last.value, LogicValue.one);
    expect(downstream.data.data.validCount.value.toInt(), 3);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test(
      'replaces an accepted terminal beat with the next frame without a bubble',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyAndValidInterface<Frame<MaskedLanes<Logic>>>(
        Frame(MaskedLanes(_lanes('replacement_input_lanes'), Logic(width: 5))));
    final downstream =
        IrrevocableReadyValidInterface<Frame<CompactedLanes<Logic>>>(Frame(
      CompactedLanes(_lanes('replacement_output_lanes'), countWidth: 3),
    ));
    final compactor = ReadyValidFramedLaneCompactor<Logic>(
        clk: clk, reset: reset, upstream: upstream, downstream: downstream);
    await compactor.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    upstream.data.data.validMask.inject(0);
    upstream.data.last.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    // Store a one-lane terminal beat while the output is stalled.
    upstream.data.data.lanes.arrayElements.first.inject(0xa1);
    upstream.data.data.validMask.inject(0x01);
    upstream.data.last.inject(1);
    upstream.valid.inject(1);
    await clk.nextPosedge;

    // The terminal output is consumed while the first beat of the next frame
    // arrives. This must replace the retained payload, not insert a bubble.
    upstream.data.data.lanes.arrayElements.first.inject(0xb2);
    upstream.data.data.validMask.inject(0x01);
    upstream.data.last.inject(0);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    downstream.ready.inject(0);

    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.last.value, LogicValue.zero);
    expect(downstream.data.data.validCount.value.toInt(), 1);
    expect(downstream.data.data.lanes.arrayElements.first.value,
        LogicValue.ofInt(0xb2, 8));
    await Simulator.endSimulation();
  });
}
