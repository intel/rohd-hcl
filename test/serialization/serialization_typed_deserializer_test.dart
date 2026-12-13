// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// serialization_typed_deserializer_test.dart
// Tests typed structure reconstruction by Deserializer.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('reconstructs structured elements without flattening', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final enable = Logic();
    final input = _DeserializerBeat();
    final deserializer = Deserializer<_DeserializerBeat, LogicValue>(
      input,
      3,
      valueCodec: LogicValueCodec.logicValue,
      clk: clk,
      reset: reset,
      enable: enable,
    );

    await deserializer.build();
    final output = deserializer.deserialized;
    unawaited(Simulator.run());

    reset.inject(1);
    enable.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    for (final (opcode, data) in [(1, 0x11), (2, 0x22), (3, 0x33)]) {
      input.opcode.inject(opcode);
      input.data.inject(data);
      enable.inject(1);
      await clk.nextPosedge;
    }
    enable.inject(0);

    await clk.nextNegedge;
    expect(deserializer.done.value, LogicValue.one);
    expect(output.arrayElements[0].opcode.value.toInt(), 1);
    expect(output.arrayElements[0].data.value.toInt(), 0x11);
    expect(output.arrayElements[1].opcode.value.toInt(), 2);
    expect(output.arrayElements[1].data.value.toInt(), 0x22);
    expect(output.arrayElements[2].opcode.value.toInt(), 3);
    expect(output.arrayElements[2].data.value.toInt(), 0x33);

    await Simulator.endSimulation();
  });
}

class _DeserializerBeat extends LogicStructure {
  Logic get opcode => elements[0];

  Logic get data => elements[1];

  _DeserializerBeat({String? name})
      : super(
          [
            Logic(name: 'opcode', width: 3),
            Logic(name: 'data', width: 8),
          ],
          name: name ?? 'deserializerBeat',
        );

  _DeserializerBeat._clone(LogicStructure original, {String? name})
      : super(
          original.elements
              .map((element) => element.clone(name: element.name))
              .toList(),
          name: name ?? original.name,
        );

  @override
  _DeserializerBeat clone({String? name}) =>
      _DeserializerBeat._clone(this, name: name);
}
