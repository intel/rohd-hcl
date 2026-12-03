// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_return_coalescer_test.dart
// Tests counted credit-return batching.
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

  test('retains returns while stalled and releases bounded batches', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final creditReturned = Logic();
    final releaseReady = Logic();
    final coalescer = CreditReturnCoalescer(
        clk: clk,
        reset: reset,
        creditReturned: creditReturned,
        releaseReady: releaseReady,
        maximumPending: 4,
        maximumBatch: 2);
    await coalescer.build();
    unawaited(Simulator.run());

    reset.inject(1);
    creditReturned.inject(0);
    releaseReady.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    // Three individual returns are retained until the receiver accepts a
    // counted release.
    for (var index = 0; index < 3; index++) {
      creditReturned.inject(1);
      await clk.nextPosedge;
    }
    creditReturned.inject(0);
    expect(coalescer.pending.value, LogicValue.ofInt(3, 3));
    expect(coalescer.releaseValid.value, LogicValue.one);
    expect(coalescer.releaseCount.value, LogicValue.ofInt(2, 3));

    // The first release carries two credits, leaving one for the next batch.
    releaseReady.inject(1);
    await clk.nextPosedge;
    expect(coalescer.pending.value, LogicValue.ofInt(1, 3));
    expect(coalescer.releaseCount.value, LogicValue.ofInt(1, 3));

    await clk.nextPosedge;
    releaseReady.inject(0);
    expect(coalescer.pending.value, LogicValue.ofInt(0, 3));
    expect(coalescer.releaseValid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('holds a typed counted return stable after its policy pulse', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final creditReturned = Logic();
    final output = ReadyAndValidInterface<CreditReturnEvent>(
        CreditReturnEvent(countWidth: 3, poolCount: 2));
    final coalescer = CreditReturnCoalescer(
        clk: clk,
        reset: reset,
        creditReturned: creditReturned,
        returnOutput: output,
        maximumPending: 4,
        maximumBatch: 2,
        pool: 1,
        releaseGenerator:
            periodicCreditReturnReleaseGenerator(releasePeriod: 2));
    await coalescer.build();
    unawaited(Simulator.run());

    reset.inject(1);
    creditReturned.inject(0);
    output.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    creditReturned.inject(1);
    for (var cycle = 0; cycle < 3; cycle++) {
      await clk.nextPosedge;
    }
    creditReturned.inject(0);
    expect(output.valid.value, LogicValue.one);
    expect(output.data.count.value, LogicValue.ofInt(1, 3));
    expect(output.data.pool.value, LogicValue.one);

    for (var cycle = 0; cycle < 2; cycle++) {
      await clk.nextPosedge;
    }
    expect(output.valid.value, LogicValue.one);
    expect(output.data.count.value, LogicValue.ofInt(1, 3));
    output.ready.inject(1);
    await clk.nextPosedge;
    expect(coalescer.pending.value, LogicValue.ofInt(2, 3));
    await Simulator.endSimulation();
  });

  test('does not truncate maximumBatch plus one in a narrow count', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final creditReturned = Logic();
    final releaseReady = Logic();
    final coalescer = CreditReturnCoalescer(
      clk: clk,
      reset: reset,
      creditReturned: creditReturned,
      releaseReady: releaseReady,
      maximumPending: 3,
      maximumBatch: 3,
    );
    await coalescer.build();
    unawaited(Simulator.run());

    reset.inject(1);
    creditReturned.inject(0);
    releaseReady.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    creditReturned.inject(1);
    await clk.nextPosedge;
    creditReturned.inject(0);
    await clk.nextNegedge;
    expect(coalescer.pending.value, LogicValue.ofInt(1, 2));
    expect(coalescer.releaseCount.value, LogicValue.ofInt(1, 2));
    expect(coalescer.overflow.value, LogicValue.zero);
    await Simulator.endSimulation();
  });
}
