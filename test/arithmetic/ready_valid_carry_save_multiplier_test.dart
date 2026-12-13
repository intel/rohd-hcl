// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_carry_save_multiplier_test.dart
// Tests for Ready Valid Carry Save Multiplier.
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

  test('retains a blocked product and returns its credit on acceptance',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final multiplicand = ValidThenReadyInterface(Logic(width: 4));
    final multiplier = ValidThenReadyInterface(Logic(width: 4));
    final product = ReadyValidInterface(Logic(width: 8));
    final dut = ReadyValidCarrySaveMultiplier(
      clk: clk,
      reset: reset,
      multiplicand: multiplicand,
      multiplier: multiplier,
      product: product,
    );
    await dut.build();
    unawaited(Simulator.run());

    reset.inject(1);
    multiplicand.valid.inject(0);
    multiplier.valid.inject(0);
    product.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    multiplicand.data.inject(3);
    multiplier.data.inject(5);
    multiplicand.valid.inject(1);
    multiplier.valid.inject(1);
    await clk.nextNegedge;
    expect(multiplicand.ready.value.toBool(), isTrue);
    expect(multiplier.ready.value.toBool(), isTrue);
    await clk.nextPosedge;
    multiplicand.valid.inject(0);
    multiplier.valid.inject(0);

    for (var cycle = 0; cycle < dut.timing.latency; cycle++) {
      await clk.nextPosedge;
    }
    expect(product.valid.value.toBool(), isTrue);
    expect(product.data.value.toInt(), 15);
    expect(dut.credits.value.toInt(), dut.timing.maximumInFlight - 1);

    await clk.nextPosedge;
    await clk.nextPosedge;
    expect(product.valid.value.toBool(), isTrue);
    expect(product.data.value.toInt(), 15);

    product.ready.inject(1);
    await clk.nextPosedge;
    expect(product.valid.value.toBool(), isFalse);
    expect(dut.credits.value.toInt(), dut.timing.maximumInFlight);
    await Simulator.endSimulation();
  });

  test('flush discards in-flight work and restores all credits', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final flush = Logic();
    final multiplicand = ValidThenReadyInterface(Logic(width: 4));
    final multiplier = ValidThenReadyInterface(Logic(width: 4));
    final product = ReadyValidInterface(Logic(width: 8));
    final dut = ReadyValidCarrySaveMultiplier(
      clk: clk,
      reset: reset,
      multiplicand: multiplicand,
      multiplier: multiplier,
      product: product,
      flush: flush,
    );
    await dut.build();
    unawaited(Simulator.run());

    reset.inject(1);
    flush.inject(0);
    multiplicand.valid.inject(0);
    multiplier.valid.inject(0);
    product.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    multiplicand.data.inject(7);
    multiplier.data.inject(6);
    multiplicand.valid.inject(1);
    multiplier.valid.inject(1);
    await clk.nextPosedge;
    multiplicand.valid.inject(0);
    multiplier.valid.inject(0);
    expect(dut.credits.value.toInt(), dut.timing.maximumInFlight - 1);

    flush.inject(1);
    await clk.nextPosedge;
    flush.inject(0);
    expect(product.valid.value.toBool(), isFalse);
    expect(dut.credits.value.toInt(), dut.timing.maximumInFlight);

    for (var cycle = 0; cycle < dut.timing.latency; cycle++) {
      await clk.nextPosedge;
      expect(product.valid.value.toBool(), isFalse);
    }
    await Simulator.endSimulation();
  });

  test('builds when composed beneath a parent-owned interface harness',
      () async {
    final harness = _MultiplierHarness(
      Logic(),
      Logic(),
      Logic(width: 4),
      Logic(width: 4),
      Logic(),
      Logic(),
      Logic(),
    );
    await harness.build();
    expect(harness.dumpSystemVerilog(),
        contains('module ReadyValidCarrySaveMultiplier_W4_F0'));
  });
}

class _MultiplierHarness extends Module {
  _MultiplierHarness(
    Logic clk,
    Logic reset,
    Logic multiplicandData,
    Logic multiplierData,
    Logic multiplicandValid,
    Logic multiplierValid,
    Logic productReady,
  ) : super(definitionName: 'MultiplierHarness_W${multiplicandData.width}') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    multiplicandData = addInput('multiplicandData', multiplicandData, width: 4);
    multiplierData = addInput('multiplierData', multiplierData, width: 4);
    multiplicandValid = addInput('multiplicandValid', multiplicandValid);
    multiplierValid = addInput('multiplierValid', multiplierValid);
    productReady = addInput('productReady', productReady);
    final multiplicand = ValidThenReadyInterface(Logic(width: 4));
    final multiplier = ValidThenReadyInterface(Logic(width: 4));
    final product = ReadyValidInterface(Logic(width: 8));
    multiplicand.data <= multiplicandData;
    multiplicand.valid <= multiplicandValid;
    multiplier.data <= multiplierData;
    multiplier.valid <= multiplierValid;
    product.ready <= productReady;
    ReadyValidCarrySaveMultiplier(
      clk: clk,
      reset: reset,
      multiplicand: multiplicand,
      multiplier: multiplier,
      product: product,
    );
    addOutput('multiplicandReady') <= multiplicand.ready;
    addOutput('multiplierReady') <= multiplier.ready;
    addOutput('productData', width: 8) <= product.data;
    addOutput('productValid') <= product.valid;
  }
}
