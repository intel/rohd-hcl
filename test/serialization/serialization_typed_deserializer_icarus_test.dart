// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// serialization_typed_deserializer_icarus_test.dart
// Compiles nested typed deserialization with Icarus Verilog.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('nested structured deserializer compiles in Icarus', () async {
    final harness = _TypedDeserializerHarness(
      Logic(),
      Logic(),
      Logic(),
      _DeserializerBeat(name: 'inputBeat'),
    );
    await harness.build();
    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_typed_deserializer_');
    final path = '${directory.path}/typed_deserializer.sv';
    try {
      File(path).writeAsStringSync(harness.dumpSystemVerilog());
      if (!SimCompare.canRunIcarus(buildOnly: true)) {
        return;
      }
      final result = Process.runSync('iverilog', ['-g2012', '-tnull', path]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    } finally {
      directory.deleteSync(recursive: true);
    }
  });
}

class _TypedDeserializerHarness extends Module {
  _TypedDeserializerHarness(
    Logic clk,
    Logic reset,
    Logic enable,
    _DeserializerBeat input,
  ) : super(definitionName: 'TypedDeserializerHarness') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    enable = addInput('enable', enable);
    input = addTypedInput('inputBeat', input);
    final deserializer = Deserializer<_DeserializerBeat, LogicValue>(
      input,
      3,
      valueCodec: LogicValueCodec.logicValue,
      clk: clk,
      reset: reset,
      enable: enable,
    );
    final output = addTypedOutput(
      'deserialized',
      TypedLogicArray<_DeserializerBeat, LogicValue>(
        [3],
        _DeserializerBeat.new,
        name: 'deserializedBeats',
      ).clone,
    );
    for (var index = 0; index < output.arrayElements.length; index++) {
      output.arrayElements[index].opcode <=
          deserializer.deserialized.arrayElements[index].opcode;
      output.arrayElements[index].data <=
          deserializer.deserialized.arrayElements[index].data;
    }
    addOutput('count', width: deserializer.count.width) <= deserializer.count;
    addOutput('done') <= deserializer.done;
  }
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
