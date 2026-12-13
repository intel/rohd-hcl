// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_register_test.dart
// Tests ready/valid register behavior.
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

  for (final outputName in ['data', 'result']) {
    test('register definition reuse in a pipeline with $outputName output',
        () async {
      final pipeline = ReadyValidElasticPipeline<Logic>(
        clk: Logic(),
        reset: Logic(),
        upstream: ReadyValidInterface(Logic(width: 32, name: 'data')),
        downstream: ReadyValidInterface(Logic(width: 32, name: outputName)),
        depth: 8,
      );
      await pipeline.build();
      final definitions = SystemVerilogService(pipeline, register: false)
          .fileContents
          .map((file) => file.name)
          .where((name) => name.startsWith('ReadyValidRegister_'));
      expect(definitions, contains('ReadyValidRegister_W32'));
      expect(definitions, hasLength(outputName == 'data' ? 1 : 2));
    });
  }

  test('registered stage holds backpressured data and accepts a replacement',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final downstream =
        ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final register = ReadyValidRegister<Logic>(
        clk: clk, reset: reset, upstream: upstream, downstream: downstream);
    await register.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    expect(register.occupied.value, LogicValue.zero);
    expect(register.capacity, equals(1));
    expect(register.occupancy.value, LogicValue.zero);
    expect(register.empty.value, LogicValue.one);
    expect(register.full.value, LogicValue.zero);
    expect(upstream.ready.value, LogicValue.one);
    expect(downstream.valid.value, LogicValue.zero);

    upstream.valid.inject(1);
    upstream.data.inject(0x11);
    await clk.nextPosedge;

    expect(upstream.ready.previousValue, LogicValue.one);
    expect(register.occupied.value, LogicValue.one);
    expect(register.occupancy.value, LogicValue.one);
    expect(register.empty.value, LogicValue.zero);
    expect(register.full.value, LogicValue.one);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0x11, 8));

    upstream.data.inject(0x22);
    await clk.nextPosedge;

    expect(upstream.ready.previousValue, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0x11, 8));

    downstream.ready.inject(1);
    await clk.nextPosedge;

    expect(upstream.ready.previousValue, LogicValue.one);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0x22, 8));

    upstream.valid.inject(0);
    await clk.nextPosedge;

    expect(downstream.valid.value, LogicValue.zero);
    expect(register.downstream, isA<IrrevocableReadyValidInterface<Logic>>());
    await Simulator.endSimulation();
  });

  test('chained registered stages drain in order after backpressure', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final middle = ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final downstream =
        ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final first = ReadyValidRegister<Logic>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: middle,
        name: 'first');
    final second = ReadyValidRegister<Logic>(
        clk: clk,
        reset: reset,
        upstream: middle,
        downstream: downstream,
        name: 'second');
    await first.build();
    await second.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.inject(0x11);
    await clk.nextPosedge;
    upstream.data.inject(0x22);
    await clk.nextPosedge;
    upstream.data.inject(0x33);
    await clk.nextPosedge;

    expect(upstream.ready.previousValue, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0x11, 8));

    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.data.value, LogicValue.ofInt(0x22, 8));
    upstream.valid.inject(0);
    await clk.nextPosedge;
    expect(downstream.data.value, LogicValue.ofInt(0x33, 8));
    await clk.nextPosedge;

    expect(downstream.valid.value, LogicValue.zero);
    expect(first.downstream.contract, ReadyValidContract.irrevocable);
    expect(second.downstream.contract, ReadyValidContract.irrevocable);
    await Simulator.endSimulation();
  });

  test('reset flushes a stalled offer', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final downstream =
        ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final register = ReadyValidRegister<Logic>(
        clk: clk, reset: reset, upstream: upstream, downstream: downstream);
    await register.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.inject(0xaa);
    await clk.nextPosedge;
    expect(register.occupied.value, LogicValue.one);

    upstream.valid.inject(0);
    reset.inject(1);
    await clk.nextPosedge;
    expect(register.occupied.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.zero);
    expect(upstream.ready.value, LogicValue.one);
    await Simulator.endSimulation();
  });
}
