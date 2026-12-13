// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_fall_through_buffer_test.dart
// Tests fall-through ready/valid buffering.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('bypasses an empty buffer and captures a stalled offer', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final downstream =
        ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final buffer = ReadyValidFallThroughBuffer<Logic>(
        clk: clk, reset: reset, upstream: upstream, downstream: downstream);
    await buffer.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    await clk.nextPosedge;

    upstream.valid.inject(1);
    upstream.data.inject(0x11);
    await clk.nextPosedge;

    expect(downstream.valid.previousValue, LogicValue.one);
    expect(downstream.data.previousValue, LogicValue.ofInt(0x11, 8));
    expect(buffer.occupied.value, LogicValue.one);
    upstream.data.inject(0x22);
    expect(downstream.data.value, LogicValue.ofInt(0x11, 8));
    downstream.ready.inject(1);
    await clk.nextPosedge;

    expect(buffer.occupied.value, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0x22, 8));
    upstream.valid.inject(0);
    await clk.nextPosedge;

    expect(buffer.occupied.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.zero);
    expect(buffer.downstream.contract, ReadyValidContract.irrevocable);
    await Simulator.endSimulation();
  });

  test('accepts an empty-stage bypass without retaining an item', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final downstream =
        ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final buffer = ReadyValidFallThroughBuffer<Logic>(
        clk: clk, reset: reset, upstream: upstream, downstream: downstream);
    await buffer.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    await clk.nextPosedge;

    upstream.valid.inject(1);
    upstream.data.inject(0x44);
    downstream.ready.inject(1);
    await clk.nextPosedge;

    expect(upstream.ready.previousValue, LogicValue.one);
    expect(downstream.valid.previousValue, LogicValue.one);
    expect(downstream.data.previousValue, LogicValue.ofInt(0x44, 8));
    expect(buffer.occupied.value, LogicValue.zero);
    expect(buffer.capacity, equals(1));
    expect(buffer.occupancy.value, LogicValue.zero);
    expect(buffer.empty.value, LogicValue.one);
    expect(buffer.full.value, LogicValue.zero);
    upstream.valid.inject(0);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });
}
