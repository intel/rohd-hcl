// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_frame_locking_mux_test.dart
// Tests protocol-neutral packet-aware ready/valid arbitration.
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

  // Drive a competing one-beat frame throughout a two-beat frame, including a
  // valid gap between its beats, to verify that retained ownership is inactive
  // during the gap but is not reassigned.
  test('retains frame ownership across a valid gap without false valid',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstreams = List.generate(
        2,
        (_) => ReadyAndValidInterface<Frame<Logic>>(
            Frame(Logic(width: 8, name: 'data'))));
    final downstream = ReadyAndValidInterface<Frame<Logic>>(
        Frame(Logic(width: 8, name: 'data')));
    final mux = ReadyValidFrameLockingRoundRobinMux<Logic>(
        clk: clk, reset: reset, upstreams: upstreams, downstream: downstream);
    await mux.build();
    unawaited(Simulator.run());

    reset.inject(1);
    downstream.ready.inject(0);
    for (final upstream in upstreams) {
      upstream.valid.inject(0);
      upstream.data.data.inject(0);
      upstream.data.last.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    upstreams[0].valid.inject(1);
    upstreams[0].data.data.inject(0x10);
    upstreams[0].data.last.inject(0);
    upstreams[1].valid.inject(1);
    upstreams[1].data.data.inject(0x20);
    upstreams[1].data.last.inject(1);

    await clk.nextPosedge;
    expect(mux.grant.previousValue, LogicValue.ofInt(1, 2));
    expect(downstream.data.data.previousValue, LogicValue.ofInt(0x10, 8));
    expect(downstream.data.last.previousValue, LogicValue.zero);

    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(mux.grant.previousValue, LogicValue.ofInt(1, 2));
    expect(downstream.data.data.previousValue, LogicValue.ofInt(0x10, 8));

    upstreams[0].valid.inject(0);
    await clk.nextPosedge;
    expect(mux.selection.previousValue, LogicValue.ofInt(1, 2));
    expect(mux.grant.previousValue, LogicValue.ofInt(0, 2));
    expect(mux.locked.previousValue, LogicValue.one);
    expect(downstream.valid.previousValue, LogicValue.zero);
    expect(upstreams[1].ready.previousValue, LogicValue.zero);

    upstreams[0].valid.inject(1);
    upstreams[0].data.data.inject(0x11);
    upstreams[0].data.last.inject(1);
    await clk.nextPosedge;
    expect(mux.grant.previousValue, LogicValue.ofInt(1, 2));
    expect(downstream.data.data.previousValue, LogicValue.ofInt(0x11, 8));
    expect(downstream.data.last.previousValue, LogicValue.one);

    upstreams[0].valid.inject(0);
    await clk.nextPosedge;
    expect(mux.grant.previousValue, LogicValue.ofInt(2, 2));
    expect(downstream.data.data.previousValue, LogicValue.ofInt(0x20, 8));
    expect(downstream.data.last.previousValue, LogicValue.one);
    await Simulator.endSimulation();
  });
}
