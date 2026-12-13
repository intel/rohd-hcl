// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_framed_offset_counted_lane_aligner_test.dart
// Tests framed offset-aware counted-lane alignment.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

Frame<CompactedLanes<Logic>> inputFrame(String name) =>
    Frame<CompactedLanes<Logic>>(
        CompactedLanes<Logic>(
            TypedLogicArray<Logic, LogicValue>(
                [4], ({name}) => Logic(name: name, width: 8),
                name: name),
            countWidth: 3,
            name: name),
        name: name);

Frame<MaskedLanes<Logic>> outputFrame(String name) => Frame<MaskedLanes<Logic>>(
    MaskedLanes<Logic>(
        TypedLogicArray<Logic, LogicValue>(
            [4], ({name}) => Logic(name: name, width: 8),
            name: name),
        Logic(name: '${name}_mask', width: 4),
        name: name),
    name: name);

void main() {
  tearDown(Simulator.reset);

  test('rotates inputs, offsets each frame, and preserves a stalled output',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final start = Logic();
    final inputOffset = Logic(width: 2);
    final outputOffset = Logic(width: 2);
    final advanceCount = Logic(width: 3);
    final upstream =
        ReadyAndValidInterface<Frame<CompactedLanes<Logic>>>(inputFrame('in'));
    final downstream =
        ReadyAndValidInterface<Frame<MaskedLanes<Logic>>>(outputFrame('out'));
    final aligner = ReadyValidFramedOffsetCountedLaneAligner(
        clk: clk,
        reset: reset,
        start: start,
        inputOffset: inputOffset,
        outputOffset: outputOffset,
        advanceCount: advanceCount,
        upstream: upstream,
        downstream: downstream);
    await aligner.build();
    unawaited(Simulator.run());

    reset.inject(1);
    start.inject(0);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    inputOffset.inject(0);
    outputOffset.inject(0);
    advanceCount.inject(1);
    upstream.data.data.validCount.inject(0);
    upstream.data.last.inject(0);
    for (final lane in upstream.data.data.lanes.arrayElements) {
      lane.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    for (final (lane, value) in [(0, 0x10), (1, 0x11), (2, 0x12), (3, 0x13)]) {
      upstream.data.data.lanes.arrayElements[lane].inject(value);
    }
    start.inject(1);
    inputOffset.inject(2);
    outputOffset.inject(1);
    advanceCount.inject(2);
    upstream.data.data.validCount.inject(3);
    upstream.data.last.inject(1);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    start.inject(0);
    upstream.valid.inject(0);
    await clk.nextPosedge;

    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.data.validMask.value, LogicValue.ofInt(0x6, 4));
    expect(downstream.data.data.lanes.arrayElements[1].value,
        LogicValue.ofInt(0x12, 8));
    expect(downstream.data.data.lanes.arrayElements[2].value,
        LogicValue.ofInt(0x13, 8));
    expect(downstream.data.last.value, LogicValue.zero);

    advanceCount.inject(1);
    await clk.nextPosedge;
    expect(downstream.data.data.validMask.value, LogicValue.ofInt(0x6, 4));
    expect(downstream.data.data.lanes.arrayElements[1].value,
        LogicValue.ofInt(0x12, 8));

    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.data.validMask.value, LogicValue.ofInt(0x1, 4));
    expect(downstream.data.data.lanes.arrayElements[0].value,
        LogicValue.ofInt(0x10, 8));
    downstream.ready.inject(0);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.data.validMask.value, LogicValue.ofInt(0x1, 4));
    expect(downstream.data.data.lanes.arrayElements[0].value,
        LogicValue.ofInt(0x10, 8));
    expect(downstream.data.last.value, LogicValue.one);

    downstream.ready.inject(1);
    await clk.nextPosedge;
    downstream.ready.inject(0);
    for (final (lane, value) in [(0, 0x20), (1, 0x21), (2, 0x22), (3, 0x23)]) {
      upstream.data.data.lanes.arrayElements[lane].inject(value);
    }
    start.inject(1);
    inputOffset.inject(1);
    outputOffset.inject(2);
    advanceCount.inject(2);
    upstream.data.data.validCount.inject(2);
    upstream.data.last.inject(1);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    start.inject(0);
    upstream.valid.inject(0);
    await clk.nextPosedge;

    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.data.validMask.value, LogicValue.ofInt(0xc, 4));
    expect(downstream.data.data.lanes.arrayElements[2].value,
        LogicValue.ofInt(0x21, 8));
    expect(downstream.data.data.lanes.arrayElements[3].value,
        LogicValue.ofInt(0x22, 8));
    expect(downstream.data.last.value, LogicValue.one);
    await Simulator.endSimulation();
  });
}
