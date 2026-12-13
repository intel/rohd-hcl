// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_counter_test.dart
// Tests single-pool credit accounting with the ROHD-VF credit checker.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart' as vf;
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('tracks credits with ROHD-VF conservation checking', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final debit = Logic();
    final creditReturn = Logic();
    final counter = CreditCounter(
        clk: clk,
        reset: reset,
        debit: debit,
        creditReturn: creditReturn,
        maximumCredits: 2,
        initialCredits: 2);
    await counter.build();
    final checker = vf.CreditChannelChecker('checker', null,
        clk: clk,
        reset: reset,
        debit: debit,
        creditReturn: creditReturn,
        configuration: vf.CreditChannelCheckConfiguration.uniform(
            poolCount: 1, initialCredits: 2, maximumCredits: 2),
        reportViolations: false);

    unawaited(checker.run(vf.Phase()));
    unawaited(Simulator.run());
    reset.inject(1);
    debit.inject(0);
    creditReturn.inject(0);
    await clk.nextPosedge;
    expect(counter.count.value, LogicValue.ofInt(2, 2));
    expect(counter.available.value, LogicValue.one);

    reset.inject(0);
    debit.inject(1);
    await clk.nextPosedge;
    expect(counter.count.value, LogicValue.ofInt(1, 2));
    debit.inject(1);
    await clk.nextPosedge;
    expect(counter.count.value, LogicValue.ofInt(0, 2));
    expect(counter.available.value, LogicValue.zero);

    debit.inject(0);
    creditReturn.inject(1);
    await clk.nextPosedge;
    expect(counter.count.value, LogicValue.ofInt(1, 2));
    debit.inject(1);
    creditReturn.inject(1);
    await clk.nextPosedge;
    expect(counter.count.value, LogicValue.ofInt(1, 2));
    expect(checker.credits, [1]);
    expect(checker.violations, isEmpty);
    await Simulator.endSimulation();
  });

  test('saturates and flags invalid debit and return operations', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final debit = Logic();
    final creditReturn = Logic();
    final counter = CreditCounter(
        clk: clk,
        reset: reset,
        debit: debit,
        creditReturn: creditReturn,
        maximumCredits: 2,
        initialCredits: 0);
    await counter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    debit.inject(0);
    creditReturn.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    debit.inject(1);
    await clk.nextPosedge;
    expect(counter.count.value, LogicValue.ofInt(0, 2));
    expect(counter.underflow.previousValue, LogicValue.one);

    debit.inject(0);
    creditReturn.inject(1);
    await clk.nextPosedge;
    creditReturn.inject(1);
    await clk.nextPosedge;
    expect(counter.count.value, LogicValue.ofInt(2, 2));
    creditReturn.inject(1);
    await clk.nextPosedge;
    expect(counter.count.value, LogicValue.ofInt(2, 2));
    expect(counter.overflow.previousValue, LogicValue.one);
    await Simulator.endSimulation();
  });
}
