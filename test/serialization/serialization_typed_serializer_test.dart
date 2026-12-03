// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// serialization_typed_serializer_test.dart
// Tests for Serialization Typed Serializer.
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

  test('serializes structured typed elements without flattening', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final enable = Logic();
    final input = TypedLogicArray<_SerializerBeat, LogicValue>(
      [3],
      _SerializerBeat.new,
      name: 'structuredInput',
    );
    final serializer = Serializer<_SerializerBeat, LogicValue>(
      input,
      clk: clk,
      reset: reset,
      enable: enable,
    );
    await serializer.build();
    final output = serializer.serialized.scalar;
    unawaited(Simulator.run());
    reset.inject(1);
    enable.inject(0);
    _driveBeat(input.arrayElements[0], opcode: 1, data: 0x11);
    _driveBeat(input.arrayElements[1], opcode: 2, data: 0x22);
    _driveBeat(input.arrayElements[2], opcode: 3, data: 0x33);
    await clk.nextPosedge;
    reset.inject(0);

    expect(output.opcode.value.toInt(), 1);
    expect(output.data.value.toInt(), 0x11);
    enable.inject(1);
    await clk.nextPosedge;
    expect(output.opcode.value.toInt(), 2);
    expect(output.data.value.toInt(), 0x22);
    await clk.nextPosedge;
    expect(output.opcode.value.toInt(), 3);
    expect(output.data.value.toInt(), 0x33);
    expect(serializer.done.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('removes only the outer dimension from a typed array', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final enable = Logic();
    final input = TypedLogicArray<_SerializerBeat, LogicValue>(
      [2, 2],
      _SerializerBeat.new,
      name: 'matrixInput',
    );
    final serializer = Serializer<_SerializerBeat, LogicValue>(
      input,
      clk: clk,
      reset: reset,
      enable: enable,
    );
    await serializer.build();
    final output = serializer.serialized;
    expect(output.dimensions, [2]);
    unawaited(Simulator.run());
    reset.inject(1);
    enable.inject(0);
    for (var index = 0; index < 4; index++) {
      _driveBeat(
        input.arrayElements[index],
        opcode: index,
        data: 0x40 + index,
      );
    }
    await clk.nextPosedge;
    reset.inject(0);

    expect(
      output.arrayElements.map((beat) => beat.data.value.toInt()),
      [0x40, 0x41],
    );
    enable.inject(1);
    await clk.nextPosedge;
    expect(
      output.arrayElements.map((beat) => beat.data.value.toInt()),
      [0x42, 0x43],
    );
    await Simulator.endSimulation();
  });

  test('captured structured input remains stable through serialization',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final enable = Logic();
    final input = TypedLogicArray<_SerializerBeat, LogicValue>(
      [2],
      _SerializerBeat.new,
      name: 'capturedInput',
    );
    final serializer = Serializer<_SerializerBeat, LogicValue>(
      input,
      clk: clk,
      reset: reset,
      enable: enable,
      flopInput: true,
    );
    await serializer.build();
    final output = serializer.serialized.scalar;
    unawaited(Simulator.run());
    reset.inject(1);
    enable.inject(0);
    _driveBeat(input.arrayElements[0], opcode: 1, data: 0x51);
    _driveBeat(input.arrayElements[1], opcode: 2, data: 0x52);
    await clk.nextPosedge;
    reset.inject(0);
    enable.inject(1);
    await clk.nextPosedge;
    enable.inject(0);
    _driveBeat(input.arrayElements[0], opcode: 6, data: 0xa1);
    _driveBeat(input.arrayElements[1], opcode: 7, data: 0xa2);

    await clk.nextNegedge;
    expect(output.opcode.value.toInt(), 1);
    expect(output.data.value.toInt(), 0x51);
    enable.inject(1);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(output.opcode.value.toInt(), 2);
    expect(output.data.value.toInt(), 0x52);
    await Simulator.endSimulation();
  });
}

void _driveBeat(
  _SerializerBeat beat, {
  required int opcode,
  required int data,
}) {
  beat.opcode.inject(opcode);
  beat.data.inject(data);
}

class _SerializerBeat extends LogicStructure {
  Logic get opcode => elements[0];

  Logic get data => elements[1];

  _SerializerBeat({String? name})
      : super(
          [
            Logic(name: 'opcode', width: 3),
            Logic(name: 'data', width: 8),
          ],
          name: name ?? 'serializerBeat',
        );

  _SerializerBeat._clone(LogicStructure original, {String? name})
      : super(
          original.elements
              .map((element) => element.clone(name: element.name))
              .toList(),
          name: name ?? original.name,
        );

  @override
  _SerializerBeat clone({String? name}) =>
      _SerializerBeat._clone(this, name: name);
}
