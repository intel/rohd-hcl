// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_selective_fork_test.dart
// Tests buffered selective ready/valid fork completion tracking.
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

  test('delivers each selected output exactly once under skewed readiness',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final downstreams = List.generate(
        3, (_) => ReadyValidInterface<Logic>(Logic(width: 8, name: 'data')));
    final selection = Logic(width: 3);
    final fork = ReadyValidSelectiveFork<Logic>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstreams: downstreams,
        selection: selection);
    await fork.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    selection.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.inject(0xa5);
    selection.inject(0x5);
    await clk.nextPosedge;
    expect(upstream.ready.previousValue, LogicValue.one);
    expect(fork.occupied.value, LogicValue.one);
    for (var index = 0; index < downstreams.length; index++) {
      expect(downstreams[index].valid.value,
          index == 0 || index == 2 ? LogicValue.one : LogicValue.zero);
      if (index == 0 || index == 2) {
        expect(downstreams[index].data.value, LogicValue.ofInt(0xa5, 8));
      }
    }

    upstream.valid.inject(0);
    downstreams[0].ready.inject(1);
    downstreams[1].ready.inject(1);
    await clk.nextPosedge;
    expect(downstreams[0].valid.previousValue, LogicValue.one);
    expect(downstreams[2].valid.previousValue, LogicValue.one);
    expect(fork.occupied.value, LogicValue.one);
    expect(downstreams[0].valid.value, LogicValue.zero);
    expect(downstreams[2].valid.value, LogicValue.one);
    expect(upstream.ready.value, LogicValue.zero);

    downstreams[2].ready.inject(1);
    await clk.nextPosedge;
    expect(downstreams[2].valid.previousValue, LogicValue.one);
    expect(fork.occupied.value, LogicValue.zero);
    expect(upstream.ready.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('consumes an all-zero selection without occupying storage', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final downstreams = List.generate(
        2, (_) => ReadyValidInterface<Logic>(Logic(width: 8, name: 'data')));
    final selection = Logic(width: 2);
    final fork = ReadyValidSelectiveFork<Logic>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstreams: downstreams,
        selection: selection);
    await fork.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    selection.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    upstream.valid.inject(1);
    upstream.data.inject(0x5a);
    await clk.nextPosedge;

    expect(upstream.ready.previousValue, LogicValue.one);
    expect(fork.occupied.value, LogicValue.zero);
    for (final downstream in downstreams) {
      expect(downstream.valid.value, LogicValue.zero);
    }
    await Simulator.endSimulation();
  });

  test('captures the route mask with the payload and reset flushes it',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream =
        ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final downstreams = List.generate(2,
        (_) => ValidThenReadyInterface<Logic>(Logic(width: 8, name: 'data')));
    final selection = Logic(width: 2);
    final fork = ReadyValidSelectiveFork<Logic>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstreams: downstreams,
        selection: selection);
    await fork.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    selection.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.inject(0x3c);
    selection.inject(0x1);
    await clk.nextPosedge;
    selection.inject(0x2);
    upstream.valid.inject(0);
    await clk.nextPosedge;
    expect(downstreams[0].valid.previousValue, LogicValue.one);
    expect(downstreams[1].valid.previousValue, LogicValue.zero);
    expect(downstreams[0].data.previousValue, LogicValue.ofInt(0x3c, 8));

    reset.inject(1);
    await clk.nextPosedge;
    expect(fork.occupied.value, LogicValue.zero);
    for (final downstream in downstreams) {
      expect(downstream.valid.value, LogicValue.zero);
    }
    await Simulator.endSimulation();
  });
}
