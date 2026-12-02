// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// count_width_safety_test.dart
// Power-of-two boundary tests for counts, indices, credits, and occupancy.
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

  test('coalescer retains and offers four returned credits', () async {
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
      maximumBatch: 4,
    );
    await coalescer.build();
    unawaited(Simulator.run());
    reset.inject(1);
    creditReturned.inject(0);
    releaseReady.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    creditReturned.inject(1);
    for (var credit = 0; credit < 4; credit++) {
      await clk.nextPosedge;
    }
    creditReturned.inject(0);
    await clk.nextNegedge;
    expect(coalescer.pending.value.toInt(), 4);
    expect(coalescer.pending.width, 3);
    expect(coalescer.releaseCount.value.toInt(), 4);
    expect(coalescer.overflow.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('outstanding window reaches a four-request limit', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final completionCount = Logic(width: widthFor(4 + 1));
    final upstream = ReadyAndValidInterface(Logic(width: 8));
    final downstream = ReadyAndValidInterface(Logic(width: 8));
    final window = ReadyValidOutstandingWindow<Logic>(
      clk: clk,
      reset: reset,
      completionCount: completionCount,
      upstream: upstream,
      downstream: downstream,
      maximumOutstanding: 4,
    );
    await window.build();
    unawaited(Simulator.run());
    reset.inject(1);
    completionCount.inject(0);
    upstream.valid.inject(0);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    for (var request = 0; request < 4; request++) {
      await clk.nextPosedge;
    }
    expect(window.outstanding.value.toInt(), 4);
    expect(window.outstanding.width, 3);
    expect(window.full.value, LogicValue.one);
    expect(upstream.ready.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('pipeline and LIFO occupancies represent four retained entries',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final pipelineInput = ReadyValidInterface(Logic(width: 8));
    final pipelineOutput = ReadyValidInterface(Logic(width: 8));
    final pipeline = ReadyValidElasticPipeline<Logic>(
      clk: clk,
      reset: reset,
      upstream: pipelineInput,
      downstream: pipelineOutput,
      depth: 4,
    );
    final pushEnable = Logic();
    final pushData = Logic(width: 8);
    final popEnable = Logic();
    final replaceTopEnable = Logic();
    final replaceTopData = Logic(width: 8);
    final lifo = Lifo<Logic>(
      clk,
      reset,
      pushEnable: pushEnable,
      pushData: pushData,
      popEnable: popEnable,
      replaceTopEnable: replaceTopEnable,
      replaceTopData: replaceTopData,
      depth: 4,
    );
    await pipeline.build();
    await lifo.build();
    unawaited(Simulator.run());
    reset.inject(1);
    pipelineInput.valid.inject(0);
    pipelineOutput.ready.inject(0);
    pushEnable.inject(0);
    popEnable.inject(0);
    replaceTopEnable.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    pipelineInput.valid.inject(1);
    pushEnable.inject(1);
    for (var entry = 0; entry < 4; entry++) {
      pipelineInput.data.inject(entry);
      pushData.inject(entry);
      await clk.nextPosedge;
    }
    pipelineInput.valid.inject(0);
    pushEnable.inject(0);
    expect(pipeline.occupancy.value.toInt(), 4);
    expect(pipeline.occupancy.width, 3);
    expect(pipeline.full.value, LogicValue.one);
    expect(lifo.occupancy.value.toInt(), 4);
    expect(lifo.occupancy.width, 3);
    expect(lifo.full.value, LogicValue.one);
    await Simulator.endSimulation();
  });
}
