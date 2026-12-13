// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_ram_lifo_test.dart
// Tests synchronous-memory-backed ready/valid LIFO behavior.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('pops from a registered top then refills from memory', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final downstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final replaceTop = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final lifo = ReadyValidRamLifo<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      replaceTop: replaceTop,
      depth: 4,
      memoryFunctor: synchronousRegisterFileFunctor,
    );
    await lifo.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    replaceTop.valid.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream
      ..valid.inject(1)
      ..data.inject(0x11);
    await clk.nextPosedge;
    upstream.data.inject(0x22);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0x22);
    expect(lifo.peekValid.value, LogicValue.one);
    expect(lifo.peekData.value.toInt(), 0x22);

    replaceTop
      ..valid.inject(1)
      ..data.inject(0x33);
    await clk.nextPosedge;
    replaceTop.valid.inject(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0x33);
    expect(lifo.peekData.value.toInt(), 0x33);

    downstream.ready.inject(1);
    await clk.nextPosedge;
    downstream.ready.inject(0);
    expect(downstream.valid.value, LogicValue.zero);
    await clk.nextPosedge;
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0x11);
    expect(lifo.peekData.value.toInt(), 0x11);
    await Simulator.endSimulation();
  });

  test('accepts a push with ready-high downstream and replaces on pop',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final downstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final lifo = ReadyValidRamLifo<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      depth: 1,
      memoryFunctor: synchronousRegisterFileFunctor,
    );
    await lifo.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    reset.inject(0);

    upstream
      ..valid.inject(1)
      ..data.inject(0x11);
    expect(upstream.ready.value, LogicValue.one);
    await clk.nextPosedge;
    expect(lifo.occupancy.value.toInt(), 1);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0x11);

    upstream.data.inject(0x22);
    expect(upstream.ready.value, LogicValue.one);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(lifo.occupancy.value.toInt(), 1);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0x22);
    await Simulator.endSimulation();
  });
}
