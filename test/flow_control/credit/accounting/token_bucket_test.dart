// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// token_bucket_test.dart
// Tests for the protocol-neutral token bucket.
//
// 2026 December 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Bench {
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic();
  final Logic spend = Logic();
  final Logic cost = Logic(width: 3);
  late final TokenBucket bucket;

  _Bench({
    required int capacity,
    required int initialTokens,
    required int refillAmount,
    required int refillPeriod,
    TokenBucketRefillGenerator? refillGenerator,
  }) {
    bucket = TokenBucket(
      clk: clk,
      reset: reset,
      spend: spend,
      cost: cost,
      capacity: capacity,
      initialTokens: initialTokens,
      refillAmount: refillAmount,
      refillPeriod: refillPeriod,
      refillGenerator: refillGenerator,
    );
  }

  Future<void> start() async {
    await bucket.build();
    unawaited(Simulator.run());
    reset.inject(1);
    spend.inject(0);
    cost.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    reset.inject(0);
  }

  /// Drives one cycle and returns to the next negative edge.
  Future<void> step({bool spendNow = false}) async {
    spend.inject(spendNow ? 1 : 0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    spend.inject(0);
  }

  int get tokens => bucket.tokens.value.toInt();
}

class _TokenBucketPair extends Module {
  _TokenBucketPair() {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final spend = addInput('spend', Logic());
    final cost = addInput('cost', Logic(width: 3), width: 3);
    final tokens = [
      for (final name in ['first', 'second'])
        TokenBucket(
                clk: clk,
                reset: reset,
                spend: spend,
                cost: cost,
                capacity: 4,
                refillAmount: 1,
                refillPeriod: 4,
                name: name)
            .tokens,
    ];
    addOutput('tokens', width: tokens.first.width) <=
        tokens.first ^ tokens.last;
  }
}

void main() {
  tearDown(Simulator.reset);

  test('debits a funded spend and ignores an unfunded one', () async {
    final bench =
        _Bench(capacity: 4, initialTokens: 2, refillAmount: 1, refillPeriod: 4);
    await bench.start();
    expect(bench.tokens, 2);

    // Three tokens are not available, so the offered spend takes nothing.
    bench.cost.put(3);
    expect(bench.bucket.canSpend.value, LogicValue.zero);
    await bench.step(spendNow: true);
    expect(bench.tokens, 2);

    bench.cost.put(2);
    expect(bench.bucket.canSpend.value, LogicValue.one);
    await bench.step(spendNow: true);
    expect(bench.tokens, 0);

    bench.cost.put(1);
    expect(bench.bucket.canSpend.value, LogicValue.zero);
    await bench.step();

    // The refill due on the fourth edge funds a spend on that same edge.
    expect(bench.tokens, 0);
    expect(bench.bucket.canSpend.value, LogicValue.one);
    await bench.step(spendNow: true);
    expect(bench.tokens, 0);
    expect(bench.bucket.canSpend.value, LogicValue.zero);

    // An unspent refill is stored one period later.
    for (var cycle = 0; cycle < 3; cycle++) {
      await bench.step();
      expect(bench.tokens, 0);
    }
    await bench.step();
    expect(bench.tokens, 1);

    await Simulator.endSimulation();
  });

  test('saturates at capacity and drains completely', () async {
    final bench =
        _Bench(capacity: 3, initialTokens: 2, refillAmount: 2, refillPeriod: 1);
    await bench.start();

    await bench.step();
    expect(bench.tokens, 3);
    await bench.step();
    expect(bench.tokens, 3);

    // A cost above capacity can never be funded.
    bench.cost.put(4);
    expect(bench.bucket.canSpend.value, LogicValue.zero);
    await bench.step(spendNow: true);
    expect(bench.tokens, 3);

    bench.cost.put(3);
    expect(bench.bucket.canSpend.value, LogicValue.one);
    await bench.step(spendNow: true);
    expect(bench.tokens, 0);

    // A zero cost is always funded and debits nothing.
    bench.cost.put(0);
    expect(bench.bucket.canSpend.value, LogicValue.one);
    await bench.step(spendNow: true);
    expect(bench.tokens, 2);

    await Simulator.endSimulation();
  });

  test('reports only a taken spend to a custom refill supply', () async {
    // Returns one token on the cycle after each taken spend.
    final bench = _Bench(
      capacity: 2,
      initialTokens: 1,
      refillAmount: 1,
      refillPeriod: 1,
      refillGenerator: (
              {required tokens,
              required accepted,
              required clk,
              required reset,
              required tokenWidth,
              required name}) =>
          flop(clk, accepted, reset: reset).zeroExtend(tokenWidth),
    );
    await bench.start();

    bench.cost.put(2);
    await bench.step(spendNow: true);
    await bench.step();
    expect(bench.tokens, 1);

    bench.cost.put(1);
    await bench.step(spendNow: true);
    expect(bench.tokens, 0);
    await bench.step();
    expect(bench.tokens, 1);
    await bench.step();
    expect(bench.tokens, 1);

    await Simulator.endSimulation();
  });

  test('builds beneath a parent-owned hardware boundary', () async {
    final harness = _TokenBucketHarness();
    await harness.build();

    final core = harness.subModules.whereType<TokenBucket>().single;
    expect(core.inputs.keys, containsAll(['spend', 'cost']));
    expect(harness.dumpSystemVerilog(),
        contains('module TokenBucket_C4_R1_P4_I2_W3_Periodic'));
  });

  test('instances with different names share one definition', () async {
    final pair = _TokenBucketPair();
    await pair.build();
    expect(
        RegExp('^module TokenBucket', multiLine: true)
            .allMatches(pair.dumpSystemVerilog()),
        hasLength(1));
  });

  test('rejects an invalid configuration', () {
    TokenBucket build(
            {int refillAmount = 1,
            int initialTokens = 2,
            TokenBucketRefillGenerator? refillGenerator}) =>
        TokenBucket(
          clk: Logic(),
          reset: Logic(),
          spend: Logic(),
          cost: Logic(width: 3),
          capacity: 4,
          initialTokens: initialTokens,
          refillAmount: refillAmount,
          refillPeriod: 4,
          refillGenerator: refillGenerator,
        );

    expect(() => build(refillAmount: 5), throwsArgumentError);
    expect(() => build(initialTokens: 5), throwsArgumentError);
    // The supply must be exactly as wide as the token count.
    expect(
      () => build(
          refillGenerator: (
                  {required tokens,
                  required accepted,
                  required clk,
                  required reset,
                  required tokenWidth,
                  required name}) =>
              Const(1, width: tokenWidth + 1)),
      throwsArgumentError,
    );
  });
}

class _TokenBucketHarness extends Module {
  _TokenBucketHarness() : super(definitionName: 'TokenBucketHarness') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final spend = addInput('spend', Logic());
    final cost = addInput('cost', Logic(width: 3), width: 3);
    final bucket = TokenBucket(
      clk: clk,
      reset: reset,
      spend: spend,
      cost: cost,
      capacity: 4,
      initialTokens: 2,
      refillAmount: 1,
      refillPeriod: 4,
    );
    addOutput('canSpend') <= bucket.canSpend;
    addOutput('tokens', width: bucket.tokens.width) <= bucket.tokens;
  }
}
