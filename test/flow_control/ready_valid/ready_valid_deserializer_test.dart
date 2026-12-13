// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_deserializer_test.dart
// Tests ready/valid deserialization with TypedLogicArray payloads.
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

  test('rejects invalid output lengths and shapes', () {
    final upstream = ReadyValidInterface<Logic>(Logic(width: 8));
    expect(
        () => ReadyValidDeserializer<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: upstream,
            downstream: ReadyValidInterface<TypedLogicArray<Logic, LogicValue>>(
                TypedLogicArray<Logic, LogicValue>(
                    [2], ({name}) => Logic(name: name, width: 8))),
            length: 0),
        throwsArgumentError);
    expect(
        () => ReadyValidDeserializer<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: upstream,
            downstream: ReadyValidInterface<TypedLogicArray<Logic, LogicValue>>(
                TypedLogicArray<Logic, LogicValue>(
                    [2], ({name}) => Logic(name: name, width: 8))),
            length: 3),
        throwsArgumentError);
    expect(
        () => ReadyValidDeserializer<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: upstream,
            downstream: ReadyValidInterface<TypedLogicArray<Logic, LogicValue>>(
                TypedLogicArray<Logic, LogicValue>(
                    [1, 2], ({name}) => Logic(name: name, width: 8))),
            length: 2),
        throwsArgumentError);
    expect(
        () => ReadyValidDeserializer<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: upstream,
            downstream: ReadyValidInterface<TypedLogicArray<Logic, LogicValue>>(
                TypedLogicArray<Logic, LogicValue>(
                    [2], ({name}) => Logic(name: name, width: 4))),
            length: 2),
        throwsArgumentError);
  });

  test('collects accepted beats and holds a completed stalled array', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<Logic>(Logic(width: 8));
    final downstream = ReadyValidInterface<TypedLogicArray<Logic, LogicValue>>(
        TypedLogicArray<Logic, LogicValue>(
            [3], ({name}) => Logic(name: name, width: 8),
            name: 'output'));
    final deserializer = ReadyValidDeserializer<Logic>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        length: 3);
    await deserializer.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    for (final value in [0x11, 0x22, 0x33]) {
      upstream.data.inject(value);
      upstream.valid.inject(1);
      await clk.nextPosedge;
      expect(upstream.ready.previousValue, LogicValue.one);
    }
    upstream.valid.inject(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.arrayElements.map((element) => element.value), [
      LogicValue.ofInt(0x11, 8),
      LogicValue.ofInt(0x22, 8),
      LogicValue.ofInt(0x33, 8)
    ]);
    expect(upstream.ready.value, LogicValue.zero);

    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.arrayElements.map((element) => element.value), [
      LogicValue.ofInt(0x11, 8),
      LogicValue.ofInt(0x22, 8),
      LogicValue.ofInt(0x33, 8)
    ]);

    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.zero);
    expect(upstream.ready.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('flushes partial data on reset and backpressures a full output',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<Logic>(Logic(width: 8));
    final downstream = ReadyValidInterface<TypedLogicArray<Logic, LogicValue>>(
        TypedLogicArray<Logic, LogicValue>(
            [1], ({name}) => Logic(name: name, width: 8),
            name: 'output'));
    final deserializer = ReadyValidDeserializer<Logic>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        length: 1);
    await deserializer.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    upstream.data.inject(0x11);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(
        downstream.data.arrayElements.single.value, LogicValue.ofInt(0x11, 8));

    upstream.data.inject(0x22);
    await clk.nextPosedge;
    expect(upstream.ready.previousValue, LogicValue.zero);
    expect(
        downstream.data.arrayElements.single.value, LogicValue.ofInt(0x11, 8));

    reset.inject(1);
    await clk.nextPosedge;
    expect(deserializer.outputOccupied.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.zero);

    reset.inject(0);
    upstream.data.inject(0x33);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(
        downstream.data.arrayElements.single.value, LogicValue.ofInt(0x33, 8));
    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('aggregates structured leaves in input order', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<_Beat>(_Beat(name: 'input'));
    final downstream = ReadyValidInterface<TypedLogicArray<_Beat, LogicValue>>(
        TypedLogicArray<_Beat, LogicValue>([2], _Beat.new, name: 'output'));
    final deserializer = ReadyValidDeserializer<_Beat>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        length: 2);
    await deserializer.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    upstream.valid.inject(1);
    upstream.data.payload.inject(0x4a);
    upstream.data.marker.inject(1);
    await clk.nextPosedge;
    upstream.data.payload.inject(0x5b);
    upstream.data.marker.inject(2);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.arrayElements[0].payload.value,
        LogicValue.ofInt(0x4a, 8));
    expect(
        downstream.data.arrayElements[0].marker.value, LogicValue.ofInt(1, 2));
    expect(downstream.data.arrayElements[1].payload.value,
        LogicValue.ofInt(0x5b, 8));
    expect(
        downstream.data.arrayElements[1].marker.value, LogicValue.ofInt(2, 2));
    await Simulator.endSimulation();
  });
}
