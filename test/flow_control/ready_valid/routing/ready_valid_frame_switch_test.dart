// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_frame_switch_test.dart
// Tests frame-aware destination-routed ready/valid switching.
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

  test('retains an input-to-output route through an accepted terminal beat',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstreams = List.generate(
        2,
        (index) => ReadyAndValidInterface<Frame<Logic>>(
            Frame(Logic(width: 9, name: 'data_$index'))));
    final downstreams = List.generate(
        2,
        (index) => ReadyAndValidInterface<Frame<Logic>>(
            Frame(Logic(width: 9, name: 'data_$index'))));
    final frameSwitch = ReadyValidFrameSwitch<Logic>(
        clk: clk,
        reset: reset,
        upstreams: upstreams,
        downstreams: downstreams,
        destinationGenerator: (data) => data[8]);
    await frameSwitch.build();
    unawaited(Simulator.run());

    reset.inject(1);
    for (final upstream in upstreams) {
      upstream.valid.inject(0);
      upstream.data.data.inject(0);
      upstream.data.last.inject(0);
    }
    for (final downstream in downstreams) {
      downstream.ready.inject(1);
    }
    await clk.nextPosedge;
    reset.inject(0);

    // Input zero begins a frame for output zero.
    upstreams[0].valid.inject(1);
    upstreams[0].data.data.inject(0x10);
    upstreams[0].data.last.inject(0);
    await clk.nextPosedge;
    expect(downstreams[0].data.data.previousValue, LogicValue.ofInt(0x10, 9));
    expect(downstreams[0].valid.previousValue, LogicValue.one);

    // A malformed later beat changes destination to one. Ownership must stay
    // with output zero until the terminal beat is accepted.
    upstreams[0].data.data.inject(0x110);
    await clk.nextPosedge;
    expect(downstreams[0].data.data.previousValue, LogicValue.ofInt(0x110, 9));
    expect(downstreams[0].valid.previousValue, LogicValue.one);
    expect(downstreams[1].valid.previousValue, LogicValue.zero);

    upstreams[0].data.data.inject(0x111);
    upstreams[0].data.last.inject(1);
    await clk.nextPosedge;
    expect(downstreams[0].data.data.previousValue, LogicValue.ofInt(0x111, 9));
    expect(downstreams[0].data.last.previousValue, LogicValue.one);

    // The completed frame releases output zero; a waiting one-beat frame can
    // now use output one.
    upstreams[0].valid.inject(0);
    upstreams[1].valid.inject(1);
    upstreams[1].data.data.inject(0x120);
    upstreams[1].data.last.inject(1);
    await clk.nextPosedge;
    expect(downstreams[1].data.data.previousValue, LogicValue.ofInt(0x120, 9));
    expect(downstreams[1].valid.previousValue, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('holds contention through a stalled terminal beat and rotates by frame',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstreams = List.generate(
        2,
        (index) => ReadyAndValidInterface<Frame<Logic>>(
            Frame(Logic(width: 9, name: 'data_$index'))));
    final downstream = ReadyAndValidInterface<Frame<Logic>>(
        Frame(Logic(width: 9, name: 'data')));
    final frameSwitch = ReadyValidFrameSwitch<Logic>(
        clk: clk,
        reset: reset,
        upstreams: upstreams,
        downstreams: [downstream],
        destinationGenerator: (data) => data[8]);
    await frameSwitch.build();
    unawaited(Simulator.run());

    reset.inject(1);
    for (final upstream in upstreams) {
      upstream.valid.inject(0);
      upstream.data.data.inject(0);
      upstream.data.last.inject(0);
    }
    downstream.ready.inject(1);
    await clk.nextPosedge;
    reset.inject(0);

    // Input zero wins the first frame boundary and locks the output. Input one
    // is already requesting, so any early unlock would be immediately visible.
    upstreams[0].valid.inject(1);
    upstreams[0].data.data.inject(0x10);
    upstreams[0].data.last.inject(0);
    upstreams[1].valid.inject(1);
    upstreams[1].data.data.inject(0x20);
    upstreams[1].data.last.inject(1);
    await clk.nextPosedge;
    expect(downstream.data.data.previousValue, LogicValue.ofInt(0x10, 9));
    expect(upstreams[1].ready.previousValue, LogicValue.zero);

    // A terminal marker is not a release by itself. While the terminal beat is
    // stalled, input one must remain blocked and the terminal payload stable.
    downstream.ready.inject(0);
    upstreams[0].data.data.inject(0x11);
    upstreams[0].data.last.inject(1);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.data.value, LogicValue.ofInt(0x11, 9));
    expect(downstream.data.last.value, LogicValue.one);
    expect(upstreams[1].ready.value, LogicValue.zero);

    // Acceptance of that terminal beat is the only point that releases the
    // lock and advances round-robin preference to the waiting input.
    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.data.data.previousValue, LogicValue.ofInt(0x11, 9));
    upstreams[0].valid.inject(0);
    await clk.nextPosedge;
    expect(downstream.valid.previousValue, LogicValue.one);
    expect(downstream.data.data.previousValue, LogicValue.ofInt(0x20, 9));
    expect(downstream.data.last.previousValue, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('accepts independent one-beat frames concurrently', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstreams = List.generate(
        2,
        (index) => ReadyAndValidInterface<Frame<Logic>>(
            Frame(Logic(width: 9, name: 'data_$index'))));
    final downstreams = List.generate(
        2,
        (index) => ReadyAndValidInterface<Frame<Logic>>(
            Frame(Logic(width: 9, name: 'data_$index'))));
    final frameSwitch = ReadyValidFrameSwitch<Logic>(
        clk: clk,
        reset: reset,
        upstreams: upstreams,
        downstreams: downstreams,
        destinationGenerator: (data) => data[8]);
    await frameSwitch.build();
    unawaited(Simulator.run());

    reset.inject(1);
    for (final upstream in upstreams) {
      upstream.valid.inject(0);
      upstream.data.data.inject(0);
      upstream.data.last.inject(0);
    }
    for (final downstream in downstreams) {
      downstream.ready.inject(1);
    }
    await clk.nextPosedge;
    reset.inject(0);

    // Each input targets a different output. Neither output arbitration nor
    // a transient frame lock may prevent both handshakes on this edge.
    upstreams[0].data.data.inject(0x31);
    upstreams[0].data.last.inject(1);
    upstreams[0].valid.inject(1);
    upstreams[1].data.data.inject(0x132);
    upstreams[1].data.last.inject(1);
    upstreams[1].valid.inject(1);
    await clk.nextPosedge;

    expect(upstreams[0].ready.previousValue, LogicValue.one);
    expect(upstreams[1].ready.previousValue, LogicValue.one);
    expect(downstreams[0].data.data.previousValue, LogicValue.ofInt(0x31, 9));
    expect(downstreams[1].data.data.previousValue, LogicValue.ofInt(0x132, 9));
    await Simulator.endSimulation();
  });
}
