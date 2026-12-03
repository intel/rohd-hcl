// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_counted_lane_window_test.dart
// Tests variable-advance counted-lane ready/valid windows.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

CompactedLanes<Logic> countedLanes(String name) => CompactedLanes<Logic>(
    TypedLogicArray<Logic, LogicValue>(
        [4], ({name}) => Logic(name: name, width: 8),
        name: name),
    countWidth: 3,
    name: name);

void main() {
  tearDown(Simulator.reset);

  test('slides a variable offset across counted input beats', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final advanceCount = Logic(width: 3);
    final upstream =
        ReadyAndValidInterface<CompactedLanes<Logic>>(countedLanes('in'));
    final downstream =
        ReadyAndValidInterface<CompactedLanes<Logic>>(countedLanes('out'));
    final window = ReadyValidCountedLaneWindow(
        clk: clk,
        reset: reset,
        advanceCount: advanceCount,
        upstream: upstream,
        downstream: downstream);
    await window.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    advanceCount.inject(1);
    upstream.data.validCount.inject(0);
    for (final lane in upstream.data.lanes.arrayElements) {
      lane.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    for (final (lane, value) in [(0, 0x10), (1, 0x11), (2, 0x12), (3, 0x13)]) {
      upstream.data.lanes.arrayElements[lane].inject(value);
    }
    upstream.data.validCount.inject(4);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.validCount.value, LogicValue.ofInt(4, 3));
    expect(downstream.data.lanes.arrayElements[0].value,
        LogicValue.ofInt(0x10, 8));

    advanceCount.inject(2);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    downstream.ready.inject(0);
    expect(downstream.data.validCount.value, LogicValue.ofInt(2, 3));
    expect(downstream.data.lanes.arrayElements[0].value,
        LogicValue.ofInt(0x12, 8));

    for (final (lane, value) in [(0, 0x20), (1, 0x21), (2, 0x22), (3, 0x23)]) {
      upstream.data.lanes.arrayElements[lane].inject(value);
    }
    upstream.data.validCount.inject(4);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    expect(upstream.ready.value, LogicValue.zero);
    expect(downstream.data.validCount.value, LogicValue.ofInt(2, 3));
    expect(downstream.data.lanes.arrayElements[0].value,
        LogicValue.ofInt(0x12, 8));

    advanceCount.inject(1);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    expect(downstream.data.validCount.value, LogicValue.ofInt(4, 3));
    expect(downstream.data.lanes.arrayElements[0].value,
        LogicValue.ofInt(0x13, 8));
    expect(downstream.data.lanes.arrayElements[1].value,
        LogicValue.ofInt(0x20, 8));

    advanceCount.inject(7);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(window.invalidAdvance.previousValue, LogicValue.one);
    expect(downstream.data.validCount.value, LogicValue.ofInt(1, 3));
    expect(downstream.data.lanes.arrayElements[0].value,
        LogicValue.ofInt(0x23, 8));
    await Simulator.endSimulation();
  });

  test('holds a partial advertised window stable while stalled', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final advanceCount = Logic(width: 3);
    final upstream =
        ReadyAndValidInterface<CompactedLanes<Logic>>(countedLanes('in'));
    final downstream =
        ReadyAndValidInterface<CompactedLanes<Logic>>(countedLanes('out'));
    final window = ReadyValidCountedLaneWindow(
        clk: clk,
        reset: reset,
        advanceCount: advanceCount,
        upstream: upstream,
        downstream: downstream);
    await window.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    upstream.data.inject(0);
    downstream.ready.inject(0);
    advanceCount.inject(1);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.data.lanes.arrayElements[0].inject(0xa1);
    upstream.data.validCount.inject(1);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.validCount.value.toInt(), 1);
    expect(downstream.data.lanes.arrayElements[0].value.toInt(), 0xa1);
    expect(upstream.ready.value, LogicValue.zero);

    upstream.data.lanes.arrayElements[0].inject(0xb1);
    upstream.data.lanes.arrayElements[1].inject(0xb2);
    upstream.data.validCount.inject(2);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    expect(upstream.ready.value, LogicValue.zero);
    expect(downstream.data.validCount.value.toInt(), 1);
    expect(downstream.data.lanes.arrayElements[0].value.toInt(), 0xa1);

    downstream.ready.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.validCount.value.toInt(), 2);
    expect(downstream.data.lanes.arrayElements[0].value.toInt(), 0xb1);
    expect(downstream.data.lanes.arrayElements[1].value.toInt(), 0xb2);
    await Simulator.endSimulation();
  });
}
