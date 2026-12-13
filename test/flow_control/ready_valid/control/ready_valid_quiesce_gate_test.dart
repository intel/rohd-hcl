// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_quiesce_gate_test.dart
// Tests ready/valid admission quiescing and drain tracking.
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

  test('blocks admissions and drains counted outstanding work', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final quiesce = Logic();
    final completionCount = Logic(width: 2);
    final upstream = ReadyAndValidInterface<Logic>(
      Logic(name: 'data', width: 8),
    );
    final downstream = ReadyAndValidInterface<Logic>(
      Logic(name: 'data', width: 8),
    );
    final gate = ReadyValidQuiesceGate<Logic>(
      clk: clk,
      reset: reset,
      quiesce: quiesce,
      completionCount: completionCount,
      upstream: upstream,
      downstream: downstream,
      maximumInFlight: 2,
    );
    await gate.build();
    unawaited(Simulator.run());

    reset.inject(1);
    quiesce.inject(0);
    completionCount.inject(0);
    upstream.valid.inject(0);
    upstream.data.inject(0);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.inject(0x10);
    await clk.nextPosedge;
    upstream.data.inject(0x11);
    await clk.nextPosedge;
    expect(gate.inFlight.value.toInt(), 2);
    expect(gate.full.value, LogicValue.one);
    expect(upstream.ready.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.zero);

    completionCount.inject(1);
    upstream.data.inject(0x12);
    await clk.nextPosedge;
    expect(
      gate.inFlight.value.toInt(),
      2,
      reason: 'One completion admits one same-cycle replacement.',
    );
    expect(upstream.ready.previousValue, LogicValue.one);
    expect(downstream.valid.previousValue, LogicValue.one);

    upstream.valid.inject(0);
    quiesce.inject(1);
    await clk.nextPosedge;
    expect(gate.inFlight.value.toInt(), 1);
    expect(gate.drained.value, LogicValue.zero);
    expect(upstream.ready.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.zero);
    await clk.nextPosedge;
    completionCount.inject(0);
    expect(gate.inFlight.value.toInt(), 0);
    expect(gate.drained.value, LogicValue.one);

    completionCount.inject(1);
    await clk.nextPosedge;
    expect(gate.invalidCompletion.previousValue, LogicValue.one);
    expect(gate.inFlight.value.toInt(), 0);

    completionCount.inject(0);
    quiesce.inject(0);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    expect(upstream.ready.previousValue, LogicValue.one);
    expect(gate.inFlight.value.toInt(), 1);
    await Simulator.endSimulation();
  });
}
