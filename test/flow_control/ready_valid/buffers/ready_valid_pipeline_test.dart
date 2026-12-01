// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_pipeline_test.dart
// Tests registered ready/valid pipeline stages.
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

  test('registered pipeline delays an empty-pipeline transfer by its depth',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final downstream =
        ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final pipeline = ReadyValidElasticPipeline<Logic>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        depth: 2);
    await pipeline.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    reset.inject(0);
    upstream.valid.inject(1);
    upstream.data.inject(0x11);

    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.zero);
    expect(pipeline.capacity, equals(2));
    expect(pipeline.occupancy.value.toInt(), equals(1));
    expect(pipeline.empty.value.toInt(), equals(0));
    expect(pipeline.full.value.toInt(), equals(0));
    upstream.valid.inject(0);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0x11, 8));
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.zero);
    expect(pipeline.occupancy.value.toInt(), equals(0));
    expect(pipeline.empty.value.toInt(), equals(1));
    expect(pipeline.downstream.contract, ReadyValidContract.irrevocable);
    await Simulator.endSimulation();
  });

  test('fall-through pipeline bypasses when its stages are empty', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final downstream =
        ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final pipeline = ReadyValidElasticPipeline<Logic>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        depth: 2,
        fallThrough: true);
    await pipeline.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    reset.inject(0);
    upstream.valid.inject(1);
    upstream.data.inject(0x22);

    await clk.nextPosedge;
    expect(downstream.valid.previousValue, LogicValue.one);
    expect(downstream.data.previousValue, LogicValue.ofInt(0x22, 8));
    expect(pipeline.occupancy.value.toInt(), equals(0));
    expect(pipeline.empty.value.toInt(), equals(1));
    upstream.valid.inject(0);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('rejects a pipeline with no stages', () {
    expect(
        () => ReadyValidElasticPipeline<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: ReadyValidInterface<Logic>(Logic(width: 8, name: 'data')),
            downstream:
                ReadyValidInterface<Logic>(Logic(width: 8, name: 'data')),
            depth: 0),
        throwsArgumentError);
  });
}
