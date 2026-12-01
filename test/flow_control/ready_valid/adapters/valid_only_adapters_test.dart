// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// valid_only_adapters_test.dart
// Tests valid-only and ready/valid traffic adaptors.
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

  test('valid-only source adapter retains one item then reports overflow',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final source = ValidOnlyInterface<Logic>(Logic(width: 8, name: 'data'));
    final downstream =
        ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final adapter = ValidOnlyToReadyValidDropAdapter<Logic>(
        clk: clk, reset: reset, upstream: source, downstream: downstream);
    await adapter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    source.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    source.valid.inject(1);
    source.data.inject(0x11);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0x11, 8));

    source.data.inject(0x22);
    await clk.nextPosedge;
    expect(adapter.dropped.previousValue, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0x11, 8));

    source.valid.inject(0);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('ready-only source adapter captures a stalled item without loss',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final source = ReadyOnlyInterface<Logic>(Logic(width: 8, name: 'data'));
    final downstream =
        ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final adapter = ReadyOnlyToReadyValidAdapter<Logic>(
        clk: clk, reset: reset, upstream: source, downstream: downstream);
    await adapter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    source.data.inject(0x44);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    await clk.nextPosedge;

    expect(downstream.valid.previousValue, LogicValue.one);
    expect(downstream.data.previousValue, LogicValue.ofInt(0x44, 8));
    source.data.inject(0x55);
    await clk.nextPosedge;
    expect(source.ready.previousValue, LogicValue.zero);
    expect(downstream.data.value, LogicValue.ofInt(0x44, 8));

    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.data.value, LogicValue.ofInt(0x55, 8));
    await Simulator.endSimulation();
  });

  test('ready-valid sink adapter accepts every valid-only transfer', () async {
    final clk = SimpleClockGenerator(10).clk;
    final upstream = ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final sink = ValidOnlyInterface<Logic>(Logic(width: 8, name: 'data'));
    final adapter = ReadyValidToValidOnlyAdapter<Logic>(
        upstream: upstream, downstream: sink);
    await adapter.build();
    unawaited(Simulator.run());

    upstream.valid.inject(1);
    upstream.data.inject(0x33);
    await clk.nextPosedge;

    expect(upstream.ready.previousValue, LogicValue.one);
    expect(sink.valid.previousValue, LogicValue.one);
    expect(sink.data.previousValue, LogicValue.ofInt(0x33, 8));
    await Simulator.endSimulation();
  });
}
