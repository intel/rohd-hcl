// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_serializer_test.dart
// Tests ready/valid serialization with TypedLogicArray payloads.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Beat extends LogicStructure {
  Logic get payload => elements[0];
  Logic get marker => elements[1];

  _Beat({String? name})
      : super(
            [Logic(name: 'payload', width: 8), Logic(name: 'marker', width: 2)],
            name: name ?? 'beat');

  _Beat._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _Beat clone({String? name}) => _Beat._clone(this, name: name);
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('rejects a multidimensional input array', () {
    expect(
        () => ReadyValidSerializer<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: ReadyValidInterface<TypedLogicArray<Logic, LogicValue>>(
                TypedLogicArray<Logic, LogicValue>(
                    [2, 2], ({name}) => Logic(name: name, width: 8))),
            downstream: ReadyValidInterface<Logic>(Logic(width: 8))),
        throwsArgumentError);
  });

  test('serializes in order and holds a stalled output beat', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<TypedLogicArray<Logic, LogicValue>>(
        TypedLogicArray<Logic, LogicValue>(
            [3], ({name}) => Logic(name: name, width: 8),
            name: 'input'));
    final downstream = ReadyValidInterface<Logic>(Logic(width: 8));
    final serializer = ReadyValidSerializer<Logic>(
        clk: clk, reset: reset, upstream: upstream, downstream: downstream);
    await serializer.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.data.arrayElements[0].inject(0x11);
    upstream.data.arrayElements[1].inject(0x22);
    upstream.data.arrayElements[2].inject(0x33);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(upstream.ready.previousValue, LogicValue.one);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0x11, 8));

    upstream.data.arrayElements[0].inject(0xaa);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0x11, 8));
    expect(serializer.index.value, LogicValue.ofInt(0, 2));

    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.data.value, LogicValue.ofInt(0x22, 8));
    expect(serializer.index.value, LogicValue.ofInt(1, 2));
    await clk.nextPosedge;
    expect(downstream.data.value, LogicValue.ofInt(0x33, 8));
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.zero);
    expect(serializer.active.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('flushes a partial array on reset and hands off one-element arrays',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<TypedLogicArray<Logic, LogicValue>>(
        TypedLogicArray<Logic, LogicValue>(
            [1], ({name}) => Logic(name: name, width: 8),
            name: 'input'));
    final downstream = ReadyValidInterface<Logic>(Logic(width: 8));
    final serializer = ReadyValidSerializer<Logic>(
        clk: clk, reset: reset, upstream: upstream, downstream: downstream);
    await serializer.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    upstream.data.arrayElements.single.inject(0x11);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0x11, 8));

    reset.inject(1);
    upstream.valid.inject(0);
    await clk.nextPosedge;
    expect(serializer.active.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.zero);

    reset.inject(0);
    upstream.data.arrayElements.single.inject(0x22);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    expect(downstream.data.value, LogicValue.ofInt(0x22, 8));
    upstream.data.arrayElements.single.inject(0x33);
    await clk.nextPosedge;
    expect(upstream.ready.previousValue, LogicValue.zero);
    expect(downstream.data.value, LogicValue.ofInt(0x22, 8));

    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0x33, 8));
    await Simulator.endSimulation();
  });

  test('preserves structured array leaves through serialization', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<TypedLogicArray<_Beat, LogicValue>>(
        TypedLogicArray<_Beat, LogicValue>([2], _Beat.new, name: 'input'));
    final downstream = ReadyValidInterface<_Beat>(_Beat(name: 'output'));
    final serializer = ReadyValidSerializer<_Beat>(
        clk: clk, reset: reset, upstream: upstream, downstream: downstream);
    await serializer.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    downstream.ready.inject(1);
    upstream.data.arrayElements[0].payload.inject(0x4a);
    upstream.data.arrayElements[0].marker.inject(1);
    upstream.data.arrayElements[1].payload.inject(0x5b);
    upstream.data.arrayElements[1].marker.inject(2);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(downstream.data.payload.value, LogicValue.ofInt(0x4a, 8));
    expect(downstream.data.marker.value, LogicValue.ofInt(1, 2));
    await clk.nextPosedge;
    expect(downstream.data.payload.value, LogicValue.ofInt(0x5b, 8));
    expect(downstream.data.marker.value, LogicValue.ofInt(2, 2));
    await Simulator.endSimulation();
  });
}
