// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_skid_buffer_test.dart
// Tests typed ready/valid skid-buffer backpressure behavior.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Packet extends LogicStructure {
  Logic get tag => elements[0];
  Logic get payload => elements[1];

  _Packet()
      : super([Logic(name: 'tag', width: 4), Logic(name: 'payload', width: 8)],
            name: 'packet');

  _Packet._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _Packet clone({String? name}) => _Packet._clone(this, name: name);
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('captures a backpressured offer without a ready timing path', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<_Packet>(_Packet());
    final downstream = ReadyValidInterface<_Packet>(_Packet());
    final buffer = ReadyValidSkidBuffer<_Packet>(
        clk: clk, reset: reset, upstream: upstream, downstream: downstream);
    await buffer.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.tag.inject(1);
    upstream.data.payload.inject(0x11);
    await clk.nextPosedge;

    expect(upstream.ready.previousValue, LogicValue.one);
    expect(downstream.valid.previousValue, LogicValue.one);
    expect(downstream.data.tag.previousValue, LogicValue.ofInt(1, 4));
    expect(downstream.data.payload.previousValue, LogicValue.ofInt(0x11, 8));
    expect(buffer.occupied.value, LogicValue.one);
    expect(buffer.capacity, equals(1));
    expect(buffer.occupancy.value, LogicValue.one);
    expect(buffer.empty.value, LogicValue.zero);
    expect(buffer.full.value, LogicValue.one);
    expect(upstream.ready.value, LogicValue.zero);

    upstream.data.tag.inject(2);
    upstream.data.payload.inject(0x22);
    downstream.ready.inject(1);
    await clk.nextPosedge;

    expect(downstream.data.tag.previousValue, LogicValue.ofInt(1, 4));
    expect(downstream.data.payload.previousValue, LogicValue.ofInt(0x11, 8));
    expect(buffer.occupied.value, LogicValue.zero);
    expect(upstream.ready.value, LogicValue.one);

    await clk.nextPosedge;
    expect(downstream.data.tag.previousValue, LogicValue.ofInt(2, 4));
    expect(downstream.data.payload.previousValue, LogicValue.ofInt(0x22, 8));
    expect(buffer.downstream.contract, ReadyValidContract.irrevocable);
    await Simulator.endSimulation();
  });

  test('reset flushes a captured skid offer', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<_Packet>(_Packet());
    final downstream = ReadyValidInterface<_Packet>(_Packet());
    final buffer = ReadyValidSkidBuffer<_Packet>(
        clk: clk, reset: reset, upstream: upstream, downstream: downstream);
    await buffer.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.tag.inject(1);
    upstream.data.payload.inject(0x11);
    await clk.nextPosedge;
    expect(buffer.occupied.value, LogicValue.one);

    upstream.valid.inject(0);
    reset.inject(1);
    await clk.nextPosedge;
    expect(buffer.occupied.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.zero);
    expect(upstream.ready.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('admission blocks new offers but drains an occupied entry', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final admission = Logic();
    final upstream = ReadyValidInterface<_Packet>(_Packet());
    final downstream = ReadyValidInterface<_Packet>(_Packet());
    final buffer = ReadyValidSkidBuffer<_Packet>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        admission: admission);
    await buffer.build();
    unawaited(Simulator.run());

    reset.inject(1);
    admission.inject(0);
    upstream.valid.inject(0);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.tag.inject(1);
    upstream.data.payload.inject(0x11);
    await Simulator.tick();
    expect(upstream.ready.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.zero);
    expect(buffer.occupied.value, LogicValue.zero);

    admission.inject(1);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    expect(buffer.occupied.value, LogicValue.one);

    admission.inject(0);
    upstream.data.tag.inject(2);
    upstream.data.payload.inject(0x22);
    await Simulator.tick();
    expect(upstream.ready.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.tag.value, LogicValue.ofInt(1, 4));
    expect(downstream.data.payload.value, LogicValue.ofInt(0x11, 8));

    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(buffer.occupied.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.zero);
    expect(upstream.ready.value, LogicValue.zero);

    await Simulator.endSimulation();
  });
}
