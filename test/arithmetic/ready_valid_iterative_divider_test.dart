// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_iterative_divider_test.dart
// Tests for Ready Valid Iterative Divider.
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

  test('retains a completed quotient and remainder until accepted', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final command = ValidThenReadyInterface(DivisionRequest(dataWidth: 8));
    final result = ReadyValidInterface(DivisionResult(dataWidth: 8));
    final dut = ReadyValidIterativeDivider(
      clk: clk,
      reset: reset,
      upstream: command,
      downstream: result,
    );
    await dut.build();
    unawaited(Simulator.run());

    reset.inject(1);
    command.valid.inject(0);
    result.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    command.data.dividend.inject(19);
    command.data.divisor.inject(4);
    command.data.isSigned.inject(0);
    command.valid.inject(1);
    await clk.nextNegedge;
    expect(command.ready.value, LogicValue.one);
    await clk.nextPosedge;
    command.valid.inject(0);

    for (var cycle = 0;
        cycle < 32 && result.valid.value != LogicValue.one;
        cycle++) {
      await clk.nextPosedge;
    }
    expect(result.valid.value, LogicValue.one);
    expect(result.data.quotient.value.toInt(), 4);
    expect(result.data.remainder.value.toInt(), 3);
    expect(result.data.divZero.value, LogicValue.zero);
    expect(command.ready.value, LogicValue.zero);

    await clk.nextPosedge;
    expect(result.valid.value, LogicValue.one);
    expect(result.data.quotient.value.toInt(), 4);
    expect(result.data.remainder.value.toInt(), 3);

    result.ready.inject(1);
    await clk.nextPosedge;
    expect(result.valid.value, LogicValue.zero);
    expect(command.ready.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('reports divide by zero through the retained result channel', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final command = ValidThenReadyInterface(DivisionRequest(dataWidth: 8));
    final result = ReadyValidInterface(DivisionResult(dataWidth: 8));
    final dut = ReadyValidIterativeDivider(
      clk: clk,
      reset: reset,
      upstream: command,
      downstream: result,
    );
    await dut.build();
    unawaited(Simulator.run());

    reset.inject(1);
    command.valid.inject(0);
    result.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    command.data.dividend.inject(19);
    command.data.divisor.inject(0);
    command.data.isSigned.inject(0);
    command.valid.inject(1);
    await clk.nextPosedge;
    command.valid.inject(0);

    for (var cycle = 0;
        cycle < 8 && result.valid.value != LogicValue.one;
        cycle++) {
      await clk.nextPosedge;
    }
    expect(result.valid.value, LogicValue.one);
    expect(result.data.divZero.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('builds beneath a parent-owned interface harness', () async {
    final harness = _DividerHarness(
      Logic(),
      Logic(),
      Logic(width: 8),
      Logic(width: 8),
      Logic(),
      Logic(),
      Logic(),
    );
    await harness.build();
    expect(
        harness.outputs.keys,
        containsAll(
            ['ready', 'quotient', 'remainder', 'divZero', 'resultValid']));
  });
}

class _DividerHarness extends Module {
  _DividerHarness(
    Logic clk,
    Logic reset,
    Logic dividend,
    Logic divisor,
    Logic isSigned,
    Logic valid,
    Logic resultReady,
  ) : super(definitionName: 'DividerHarness_W8') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    dividend = addInput('dividend', dividend, width: 8);
    divisor = addInput('divisor', divisor, width: 8);
    isSigned = addInput('isSigned', isSigned);
    valid = addInput('valid', valid);
    resultReady = addInput('resultReady', resultReady);
    final command = ValidThenReadyInterface(DivisionRequest(dataWidth: 8));
    final result = ReadyValidInterface(DivisionResult(dataWidth: 8));
    command.data.dividend <= dividend;
    command.data.divisor <= divisor;
    command.data.isSigned <= isSigned;
    command.valid <= valid;
    result.ready <= resultReady;
    ReadyValidIterativeDivider(
      clk: clk,
      reset: reset,
      upstream: command,
      downstream: result,
    );
    addOutput('ready') <= command.ready;
    addOutput('quotient', width: 8) <= result.data.quotient;
    addOutput('remainder', width: 8) <= result.data.remainder;
    addOutput('divZero') <= result.data.divZero;
    addOutput('resultValid') <= result.valid;
  }
}
