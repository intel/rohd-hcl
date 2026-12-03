// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_register_slice_test.dart
// Tests the two-entry timing-cut ready/valid register slice.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('registers both directions and sustains one transfer per cycle',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream =
        ReadyValidInterface<Logic>(Logic(width: 8, name: 'registerSliceData'));
    final downstream =
        ReadyValidInterface<Logic>(Logic(width: 8, name: 'registerSliceData'));
    final slice = ReadyValidRegisterSlice<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
    );
    await slice.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream
      ..valid.inject(0)
      ..data.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream
      ..valid.inject(1)
      ..data.inject(0x11);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.zero,
        reason: 'The forward offer must cross a register boundary.');
    await clk.nextPosedge;
    expect(downstream.data.value.toInt(), 0x11);

    downstream.ready.inject(1);
    upstream.data.inject(0x22);
    await clk.nextPosedge;
    expect(downstream.data.value.toInt(), 0x22);
    upstream.data.inject(0x33);
    await clk.nextPosedge;
    expect(downstream.data.value.toInt(), 0x33);

    downstream.ready.inject(0);
    await Simulator.tick();
    final readyBeforeChange = upstream.ready.value;
    downstream.ready.inject(1);
    await Simulator.tick();
    expect(upstream.ready.value, readyBeforeChange,
        reason:
            'Downstream ready must not feed upstream ready combinationally.');
    expect(slice.capacity, 2);
    expect(slice.downstream.contract, ReadyValidContract.irrevocable);

    upstream.valid.inject(0);
    await clk.nextPosedge;
    await Simulator.endSimulation();
  });

  test('retains two ordered items and destructively flushes them', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final flush = Logic();
    final upstream =
        ReadyValidInterface<Logic>(Logic(width: 8, name: 'registerSliceData'));
    final downstream =
        ReadyValidInterface<Logic>(Logic(width: 8, name: 'registerSliceData'));
    final slice = ReadyValidRegisterSlice<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      flush: flush,
    );
    await slice.build();
    unawaited(Simulator.run());

    reset.inject(1);
    flush.inject(0);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream
      ..valid.inject(1)
      ..data.inject(0x41);
    await clk.nextPosedge;
    upstream.data.inject(0x42);
    await clk.nextPosedge;

    expect(slice.occupancy.value.toInt(), 2);
    expect(slice.full.value, LogicValue.one);
    expect(upstream.ready.value, LogicValue.zero);
    expect(downstream.data.value.toInt(), 0x41);

    upstream.valid.inject(0);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(slice.occupancy.value.toInt(), 1);
    expect(downstream.data.value.toInt(), 0x42);

    downstream.ready.inject(0);
    flush.inject(1);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0x42);
    await clk.nextPosedge;
    expect(slice.empty.value, LogicValue.one);
    expect(downstream.valid.value, LogicValue.zero);
    expect(upstream.ready.value, LogicValue.zero);
    flush.inject(0);
    await Simulator.tick();
    expect(upstream.ready.value, LogicValue.one);
    await Simulator.endSimulation();
  });
}
