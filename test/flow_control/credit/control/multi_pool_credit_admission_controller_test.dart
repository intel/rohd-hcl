// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_pool_credit_admission_controller_test.dart
// Tests protocol-neutral atomic multi-pool credit admission.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  for (final (capacity, expectedWidth) in [(1, 1), (2, 2), (4, 3)]) {
    test('uses a safe count width for capacity $capacity', () async {
      final controller = MultiPoolCreditAdmissionController(
        clk: Logic(),
        reset: Logic(),
        requirements: [Logic(width: 3)],
        commit: Logic(),
        creditReturnCounts: [Logic(width: 3)],
        maximumCredits: [capacity],
        initialCredits: [capacity],
      );
      await controller.build();

      expect(controller.credits.elementWidth, expectedWidth);
      expect(controller.debitCounts.elementWidth, 3);
      expect(
        controller.inputs.keys,
        containsAll(
          ['clk', 'reset', 'requirement_0', 'commit', 'creditReturnCount_0'],
        ),
      );
    });
  }

  test('denies all pools atomically and accepts a return-funded commit',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requirements = [Logic(width: 2), Logic(width: 2)];
    final commit = Logic();
    final returns = [Logic(width: 2), Logic(width: 2)];
    final controller = MultiPoolCreditAdmissionController(
      clk: clk,
      reset: reset,
      requirements: requirements,
      commit: commit,
      creditReturnCounts: returns,
      maximumCredits: [2, 2],
      initialCredits: [2, 0],
      criticalThresholds: [0, 0],
      sameCyclePolicy: CreditSameCyclePolicy.atomicNet,
    );
    await controller.build();
    unawaited(Simulator.run());

    reset.inject(1);
    requirements[0].inject(1);
    requirements[1].inject(1);
    commit.inject(0);
    returns[0].inject(0);
    returns[1].inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    commit.inject(1);
    await clk.nextPosedge;
    expect(controller.canCommit.previousValue, LogicValue.zero);
    expect(controller.committed.previousValue, LogicValue.zero);
    expect(
      controller.debitCounts.arrayElements[0].previousValue,
      LogicValue.ofInt(0, 2),
    );
    expect(
      controller.debitCounts.arrayElements[1].previousValue,
      LogicValue.ofInt(0, 2),
    );
    expect(controller.credits.arrayElements[0].value.toInt(), 2);
    expect(controller.credits.arrayElements[1].value.toInt(), 0);

    returns[1].inject(1);
    await clk.nextPosedge;
    expect(controller.canCommit.previousValue, LogicValue.one);
    expect(controller.committed.previousValue, LogicValue.one);
    expect(
      controller.debitCounts.arrayElements[0].previousValue,
      LogicValue.ofInt(1, 2),
    );
    expect(
      controller.debitCounts.arrayElements[1].previousValue,
      LogicValue.ofInt(1, 2),
    );
    expect(controller.credits.arrayElements[0].value.toInt(), 1);
    expect(controller.credits.arrayElements[1].value.toInt(), 0);

    commit.inject(0);
    returns[1].inject(0);
    await Simulator.endSimulation();
  });

  test('rejects an overflowing return without a partial pool debit', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requirements = [Logic(width: 2), Logic(width: 2)];
    final commit = Logic();
    final returns = [Logic(width: 2), Logic(width: 2)];
    final controller = MultiPoolCreditAdmissionController(
      clk: clk,
      reset: reset,
      requirements: requirements,
      commit: commit,
      creditReturnCounts: returns,
      maximumCredits: const [2, 2],
      initialCredits: const [2, 0],
      sameCyclePolicy: CreditSameCyclePolicy.atomicNet,
    );
    await controller.build();
    unawaited(Simulator.run());

    reset.inject(1);
    requirements[0].inject(1);
    requirements[1].inject(1);
    commit.inject(0);
    returns[0].inject(0);
    returns[1].inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    commit.inject(1);
    returns[1].inject(3);
    await clk.nextPosedge;
    expect(controller.canCommit.previousValue, LogicValue.zero);
    expect(controller.committed.previousValue, LogicValue.zero);
    expect(controller.debitCounts.arrayElements[0].previousValue!.toInt(), 0);
    expect(controller.debitCounts.arrayElements[1].previousValue!.toInt(), 0);
    expect(controller.credits.arrayElements[0].value.toInt(), 2);
    expect(controller.credits.arrayElements[1].value.toInt(), 0);
    expect(controller.overflow.arrayElements[0].previousValue, LogicValue.zero);
    expect(controller.overflow.arrayElements[1].previousValue, LogicValue.one);

    returns[1].inject(1);
    await clk.nextPosedge;
    expect(controller.canCommit.previousValue, LogicValue.one);
    expect(controller.committed.previousValue, LogicValue.one);
    expect(controller.debitCounts.arrayElements[0].previousValue!.toInt(), 1);
    expect(controller.debitCounts.arrayElements[1].previousValue!.toInt(), 1);
    expect(controller.credits.arrayElements[0].value.toInt(), 1);
    expect(controller.credits.arrayElements[1].value.toInt(), 0);

    commit.inject(0);
    returns[1].inject(0);
    await Simulator.endSimulation();
  });

  test('rejects a debit larger than the pool maximum', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requirement = Logic(width: 2);
    final commit = Logic();
    final returns = Logic(width: 2);
    final controller = MultiPoolCreditAdmissionController(
      clk: clk,
      reset: reset,
      requirements: [requirement],
      commit: commit,
      creditReturnCounts: [returns],
      maximumCredits: const [2],
      initialCredits: const [0],
      sameCyclePolicy: CreditSameCyclePolicy.atomicNet,
    );
    await controller.build();
    unawaited(Simulator.run());

    reset.inject(1);
    requirement.inject(3);
    commit.inject(0);
    returns.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    commit.inject(1);
    returns.inject(2);
    await clk.nextPosedge;
    expect(controller.canCommit.previousValue, LogicValue.zero);
    expect(controller.committed.previousValue, LogicValue.zero);
    expect(
        controller.debitCounts.arrayElements.single.previousValue!.toInt(), 0);
    expect(controller.credits.arrayElements.single.value.toInt(), 2,
        reason: 'The independent legal return remains accounted.');

    returns.inject(0);
    await clk.nextPosedge;
    expect(controller.canCommit.previousValue, LogicValue.zero);
    expect(controller.committed.previousValue, LogicValue.zero);
    expect(controller.credits.arrayElements.single.value.toInt(), 2);

    commit.inject(0);
    await Simulator.endSimulation();
  });

  test('builds beneath a parent-owned hardware boundary', () async {
    final harness = _MultiPoolControllerHarness(
      Logic(),
      Logic(),
      Logic(width: 2),
      Logic(width: 2),
      Logic(),
      Logic(width: 2),
      Logic(width: 2),
    );
    await harness.build();

    expect(
      harness.outputs.keys,
      containsAll(['canCommit', 'committed', 'credit0', 'credit1']),
    );
    expect(
      harness.dumpSystemVerilog(),
      contains('module MultiPoolCreditAdmissionController_P2_'),
    );
  });
}

class _MultiPoolControllerHarness extends Module {
  _MultiPoolControllerHarness(
    Logic clk,
    Logic reset,
    Logic requirement0,
    Logic requirement1,
    Logic commit,
    Logic return0,
    Logic return1,
  ) : super(definitionName: 'MultiPoolControllerHarness') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    requirement0 =
        addInput('requirement0', requirement0, width: requirement0.width);
    requirement1 =
        addInput('requirement1', requirement1, width: requirement1.width);
    commit = addInput('commit', commit);
    return0 = addInput('return0', return0, width: return0.width);
    return1 = addInput('return1', return1, width: return1.width);
    final controller = MultiPoolCreditAdmissionController(
      clk: clk,
      reset: reset,
      requirements: [requirement0, requirement1],
      commit: commit,
      creditReturnCounts: [return0, return1],
      maximumCredits: const [2, 4],
      initialCredits: const [1, 4],
      sameCyclePolicy: CreditSameCyclePolicy.atomicNet,
    );
    addOutput('canCommit') <= controller.canCommit;
    addOutput('committed') <= controller.committed;
    addOutput('credit0', width: controller.credits.elementWidth) <=
        controller.credits.arrayElements[0];
    addOutput('credit1', width: controller.credits.elementWidth) <=
        controller.credits.arrayElements[1];
  }
}
