// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_multi_pool_credit_gate_test.dart
// Tests atomic multi-pool ready/valid credit admission.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('reserves every required pool atomically', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyAndValidInterface<Logic>(
      Logic(name: 'request', width: 8),
    );
    final downstream = ReadyAndValidInterface<Logic>(
      Logic(name: 'request', width: 8),
    );
    final returns = ReadyAndValidInterface<CreditReturnEvent>(
      CreditReturnEvent(countWidth: 2, poolCount: 2),
    );
    final gate = ReadyValidMultiPoolCreditGate<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      creditReturns: returns,
      requirementGenerator: (data) => [
        data.getRange(0, 2),
        data.getRange(2, 4),
      ],
      maximumCredits: [3, 3],
      initialCredits: [2, 0],
      criticalThresholds: [1, 1],
      sameCyclePolicy: CreditSameCyclePolicy.atomicNet,
    );
    await gate.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    upstream.data.inject(0);
    downstream.ready.inject(1);
    returns.valid.inject(0);
    returns.data.count.inject(0);
    returns.data.pool.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    // Requirements [1, 1] cannot partially consume pool 0 while pool 1 is
    // empty.
    upstream.data.inject(0x5);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    expect(upstream.ready.previousValue, LogicValue.zero);
    expect(gate.creditLimited.previousValue, LogicValue.one);
    expect(gate.credits.arrayElements[0].value, LogicValue.ofInt(2, 2));
    expect(gate.credits.arrayElements[1].value, LogicValue.ofInt(0, 2));
    expect(gate.critical.arrayElements[0].value, LogicValue.zero);
    expect(gate.critical.arrayElements[1].value, LogicValue.one);

    // One attributed return funds pool 1 while the accepted request debits
    // both pools on this edge.
    returns.data.pool.inject(1);
    returns.data.count.inject(1);
    returns.valid.inject(1);
    await clk.nextPosedge;
    expect(upstream.ready.previousValue, LogicValue.one);
    expect(returns.ready.previousValue, LogicValue.one);
    expect(
      gate.acceptedDebitCounts.arrayElements[0].previousValue,
      LogicValue.ofInt(1, 2),
    );
    expect(
      gate.acceptedDebitCounts.arrayElements[1].previousValue,
      LogicValue.ofInt(1, 2),
    );
    expect(gate.credits.arrayElements[0].value, LogicValue.ofInt(1, 2));
    expect(gate.credits.arrayElements[1].value, LogicValue.ofInt(0, 2));
    expect(gate.critical.arrayElements[0].value, LogicValue.one);
    expect(gate.critical.arrayElements[1].value, LogicValue.one);

    upstream.valid.inject(0);
    returns.valid.inject(0);
    await Simulator.endSimulation();
  });

  test('accepts simultaneous counted returns for independent pools', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final returns = [Logic(width: 2), Logic(width: 2)];
    final upstream = ReadyAndValidInterface<Logic>(
      Logic(name: 'request', width: 8),
    );
    final downstream = ReadyAndValidInterface<Logic>(
      Logic(name: 'request', width: 8),
    );
    final gate = ReadyValidMultiPoolCreditGate<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      creditReturnCounts: returns,
      requirementGenerator: (data) => [
        data.getRange(0, 2),
        data.getRange(2, 4),
      ],
      maximumCredits: [3, 3],
      initialCredits: [0, 0],
    );
    await gate.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(1);
    returns[0].inject(0);
    returns[1].inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    returns[0].inject(2);
    returns[1].inject(3);
    await clk.nextPosedge;
    expect(gate.credits.arrayElements[0].value, LogicValue.ofInt(2, 2));
    expect(gate.credits.arrayElements[1].value, LogicValue.ofInt(3, 2));
    await Simulator.endSimulation();
  });

  test('rejects an invalid return without partially debiting pools', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final returns = [Logic(width: 2), Logic(width: 2)];
    final upstream = ReadyAndValidInterface<Logic>(
      Logic(name: 'request', width: 8),
    );
    final downstream = ReadyAndValidInterface<Logic>(
      Logic(name: 'request', width: 8),
    );
    final gate = ReadyValidMultiPoolCreditGate<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      creditReturnCounts: returns,
      requirementGenerator: (data) => [
        data.getRange(0, 2),
        data.getRange(2, 4),
      ],
      maximumCredits: const [2, 2],
      initialCredits: const [2, 0],
      sameCyclePolicy: CreditSameCyclePolicy.atomicNet,
    );
    await gate.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    upstream.data.inject(0x5);
    downstream.ready.inject(1);
    returns[0].inject(0);
    returns[1].inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    returns[1].inject(3);
    await clk.nextPosedge;
    expect(upstream.ready.previousValue, LogicValue.zero);
    expect(downstream.valid.previousValue, LogicValue.zero);
    expect(gate.acceptedDebitCounts.arrayElements[0].previousValue!.toInt(), 0);
    expect(gate.acceptedDebitCounts.arrayElements[1].previousValue!.toInt(), 0);
    expect(gate.credits.arrayElements[0].value.toInt(), 2);
    expect(gate.credits.arrayElements[1].value.toInt(), 0);
    expect(gate.overflow.arrayElements[0].previousValue, LogicValue.zero);
    expect(gate.overflow.arrayElements[1].previousValue, LogicValue.one);

    returns[1].inject(1);
    await clk.nextPosedge;
    expect(upstream.ready.previousValue, LogicValue.one);
    expect(downstream.valid.previousValue, LogicValue.one);
    expect(gate.acceptedDebitCounts.arrayElements[0].previousValue!.toInt(), 1);
    expect(gate.acceptedDebitCounts.arrayElements[1].previousValue!.toInt(), 1);
    expect(gate.credits.arrayElements[0].value.toInt(), 1);
    expect(gate.credits.arrayElements[1].value.toInt(), 0);

    upstream.valid.inject(0);
    returns[1].inject(0);
    await Simulator.endSimulation();
  });

  test('preserves ready-valid backpressure around atomic commits', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final returns = [Logic(), Logic()];
    final upstream = ReadyAndValidInterface<Logic>(
      Logic(name: 'request', width: 8),
    );
    final downstream = ReadyAndValidInterface<Logic>(
      Logic(name: 'request', width: 8),
    );
    final gate = ReadyValidMultiPoolCreditGate<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      creditReturnCounts: returns,
      requirementGenerator: (data) => [
        data.getRange(0, 2),
        data.getRange(2, 4),
      ],
      maximumCredits: const [1, 1],
      initialCredits: const [1, 1],
    );
    await gate.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    upstream.data.inject(0x5);
    downstream.ready.inject(0);
    returns[0].inject(0);
    returns[1].inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    await clk.nextPosedge;
    expect(downstream.valid.previousValue, LogicValue.one);
    expect(upstream.ready.previousValue, LogicValue.zero);
    expect(gate.credits.arrayElements[0].value.toInt(), 1);
    expect(gate.credits.arrayElements[1].value.toInt(), 1);
    expect(gate.acceptedDebitCounts.arrayElements[0].previousValue!.toInt(), 0);
    expect(gate.acceptedDebitCounts.arrayElements[1].previousValue!.toInt(), 0);

    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(upstream.ready.previousValue, LogicValue.one);
    expect(gate.acceptedDebitCounts.arrayElements[0].previousValue!.toInt(), 1);
    expect(gate.acceptedDebitCounts.arrayElements[1].previousValue!.toInt(), 1);
    expect(gate.credits.arrayElements[0].value.toInt(), 0);
    expect(gate.credits.arrayElements[1].value.toInt(), 0);
    expect(upstream.ready.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.zero);
    expect(gate.creditLimited.value, LogicValue.one);

    upstream.valid.inject(0);
    await Simulator.endSimulation();
  });
}
