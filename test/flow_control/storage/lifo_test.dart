// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// lifo_test.dart
// Tests for register-backed LIFO storage and ready/valid operation.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('Lifo peeks, replaces, and pops in reverse insertion order', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final pushEnable = Logic();
    final pushData = Logic(width: 8);
    final popEnable = Logic();
    final replaceTopEnable = Logic();
    final replaceTopData = Logic(width: 8);
    final lifo = Lifo<Logic>(clk, reset,
        pushEnable: pushEnable,
        pushData: pushData,
        popEnable: popEnable,
        replaceTopEnable: replaceTopEnable,
        replaceTopData: replaceTopData,
        depth: 3);
    await lifo.build();
    unawaited(Simulator.run());

    reset.inject(1);
    pushEnable.inject(0);
    popEnable.inject(0);
    replaceTopEnable.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    pushEnable.inject(1);
    pushData.inject(0x11);
    await clk.nextPosedge;
    pushData.inject(0x22);
    await clk.nextPosedge;
    pushEnable.inject(0);
    expect(lifo.occupancy.value.toInt(), 2);
    expect(lifo.topData.value.toInt(), 0x22);

    replaceTopEnable.inject(1);
    replaceTopData.inject(0x33);
    await clk.nextPosedge;
    replaceTopEnable.inject(0);
    expect(lifo.topData.value.toInt(), 0x33);
    expect(lifo.occupancy.value.toInt(), 2);

    popEnable.inject(1);
    await clk.nextPosedge;
    popEnable.inject(0);
    expect(lifo.topData.value.toInt(), 0x11);
    expect(lifo.occupancy.value.toInt(), 1);

    pushEnable.inject(1);
    popEnable.inject(1);
    pushData.inject(0x44);
    await clk.nextPosedge;
    pushEnable.inject(0);
    popEnable.inject(0);
    expect(lifo.occupancy.value.toInt(), 1);
    expect(lifo.topData.value.toInt(), 0x44);
    await Simulator.endSimulation();
  });

  test('ReadyValidLifo pushes and pops top-first', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final downstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final lifo = ReadyValidLifo<Logic>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        depth: 2);
    await lifo.build();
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
    upstream.valid.inject(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0x22);

    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.data.value.toInt(), 0x11);
    await clk.nextPosedge;
    downstream.ready.inject(0);
    expect(downstream.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });
}
