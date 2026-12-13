// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_credit_gate_test.dart
// Tests costed ready/valid credit admission.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  Future<ReadyValidCreditGate<Logic>> buildGate(
      {required Logic clk,
      required Logic reset,
      required ReadyValidInterface<Logic> upstream,
      required ReadyValidInterface<Logic> downstream,
      required ReadyValidInterface<CreditReturnEvent> returns,
      required int initialCredits,
      int maximumCredits = 3,
      CreditSameCyclePolicy policy =
          CreditSameCyclePolicy.debitThenReturn}) async {
    final gate = ReadyValidCreditGate<Logic>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        creditReturns: returns,
        costGenerator: (data) => data.getRange(0, 2),
        maximumCredits: maximumCredits,
        initialCredits: initialCredits,
        criticalThreshold: 1,
        sameCyclePolicy: policy);
    await gate.build();
    return gate;
  }

  test('debits payload cost only on an accepted transfer', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream =
        ReadyAndValidInterface<Logic>(Logic(name: 'request', width: 8));
    final downstream =
        ReadyAndValidInterface<Logic>(Logic(name: 'request', width: 8));
    final returns = ReadyAndValidInterface<CreditReturnEvent>(
        CreditReturnEvent(countWidth: 2));
    final gate = await buildGate(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        returns: returns,
        initialCredits: 2);
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    upstream.data.inject(0);
    downstream.ready.inject(0);
    returns.valid.inject(0);
    returns.data.count.inject(0);
    returns.data.pool.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.data.inject(2);
    upstream.valid.inject(1);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    expect(gate.credits.value, LogicValue.ofInt(2, 2));

    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(gate.acceptedCost.previousValue, LogicValue.ofInt(2, 2));
    expect(gate.credits.value, LogicValue.ofInt(0, 2));
    expect(gate.critical.value, LogicValue.one);

    upstream.data.inject(1);
    expect(upstream.ready.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.zero);
    expect(gate.creditLimited.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('atomic net return can fund a same-cycle transfer', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream =
        ReadyAndValidInterface<Logic>(Logic(name: 'request', width: 8));
    final downstream =
        ReadyAndValidInterface<Logic>(Logic(name: 'request', width: 8));
    final returns = ReadyAndValidInterface<CreditReturnEvent>(
        CreditReturnEvent(countWidth: 2));
    final gate = await buildGate(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        returns: returns,
        initialCredits: 0,
        policy: CreditSameCyclePolicy.atomicNet);
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    upstream.data.inject(1);
    downstream.ready.inject(1);
    returns.valid.inject(0);
    returns.data.count.inject(0);
    returns.data.pool.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    returns.valid.inject(1);
    returns.data.count.inject(1);
    await clk.nextPosedge;
    expect(upstream.ready.previousValue, LogicValue.one);
    expect(returns.ready.previousValue, LogicValue.one);
    expect(gate.acceptedCost.previousValue, LogicValue.ofInt(1, 2));
    expect(gate.credits.value, LogicValue.ofInt(0, 2));
    expect(gate.critical.value, LogicValue.one);
    expect(gate.creditLimited.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('atomic net rejects a return that would overflow the final balance',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream =
        ReadyAndValidInterface<Logic>(Logic(name: 'request', width: 8));
    final downstream =
        ReadyAndValidInterface<Logic>(Logic(name: 'request', width: 8));
    final returns = ReadyAndValidInterface<CreditReturnEvent>(
        CreditReturnEvent(countWidth: 2));
    final gate = await buildGate(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        returns: returns,
        maximumCredits: 2,
        initialCredits: 2,
        policy: CreditSameCyclePolicy.atomicNet);
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    upstream.data.inject(1);
    downstream.ready.inject(1);
    returns.valid.inject(0);
    returns.data.count.inject(0);
    returns.data.pool.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    returns.valid.inject(1);
    returns.data.count.inject(2);
    await clk.nextPosedge;
    expect(upstream.ready.previousValue, LogicValue.zero);
    expect(downstream.valid.previousValue, LogicValue.zero);
    expect(gate.acceptedCost.previousValue, LogicValue.ofInt(0, 2));
    expect(gate.credits.value.toInt(), 2);
    expect(gate.overflow.previousValue, LogicValue.one);
    expect(gate.creditLimited.previousValue, LogicValue.one);

    returns.data.count.inject(1);
    await clk.nextPosedge;
    expect(upstream.ready.previousValue, LogicValue.one);
    expect(downstream.valid.previousValue, LogicValue.one);
    expect(gate.acceptedCost.previousValue, LogicValue.ofInt(1, 2));
    expect(gate.credits.value.toInt(), 2);
    expect(gate.overflow.previousValue, LogicValue.zero);

    upstream.valid.inject(0);
    returns.valid.inject(0);
    await Simulator.endSimulation();
  });

  test('atomic net rejects a debit not fully funded by its return', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream =
        ReadyAndValidInterface<Logic>(Logic(name: 'request', width: 8));
    final downstream =
        ReadyAndValidInterface<Logic>(Logic(name: 'request', width: 8));
    final returns = ReadyAndValidInterface<CreditReturnEvent>(
        CreditReturnEvent(countWidth: 2));
    final gate = await buildGate(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        returns: returns,
        maximumCredits: 2,
        initialCredits: 0,
        policy: CreditSameCyclePolicy.atomicNet);
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    upstream.data.inject(2);
    downstream.ready.inject(1);
    returns.valid.inject(0);
    returns.data.count.inject(0);
    returns.data.pool.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    returns.valid.inject(1);
    returns.data.count.inject(1);
    await clk.nextPosedge;
    expect(upstream.ready.previousValue, LogicValue.zero);
    expect(downstream.valid.previousValue, LogicValue.zero);
    expect(gate.acceptedCost.previousValue, LogicValue.ofInt(0, 2));
    expect(gate.credits.value.toInt(), 1,
        reason: 'The independent legal return remains accounted.');

    returns.valid.inject(0);
    await clk.nextPosedge;
    expect(upstream.ready.previousValue, LogicValue.zero);
    expect(gate.acceptedCost.previousValue, LogicValue.ofInt(0, 2));
    expect(gate.credits.value.toInt(), 1);

    returns.valid.inject(1);
    returns.data.count.inject(1);
    await clk.nextPosedge;
    expect(upstream.ready.previousValue, LogicValue.one);
    expect(gate.acceptedCost.previousValue, LogicValue.ofInt(2, 2));
    expect(gate.credits.value.toInt(), 0);

    upstream.valid.inject(0);
    returns.valid.inject(0);
    await Simulator.endSimulation();
  });
}
