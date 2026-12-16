// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// serialization_typed_serializer_icarus_test.dart
// Tests for Serialization Typed Serializer Icarus.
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
  tearDown(() async {
    await Simulator.reset();
  });

  test('nested structured serializer compiles in Icarus', () async {
    final harness = _TypedSerializerHarness(
      Logic(),
      Logic(),
      Logic(),
      TypedLogicArray<_SerializerBeat, LogicValue>(
        [3],
        _SerializerBeat.new,
        name: 'inputBeats',
      ),
    );
    await harness.build();
    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_typed_serializer_');
    final path = '${directory.path}/typed_serializer.sv';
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

    await Simulator.reset();
    final matrixHarness = _TypedMatrixSerializerHarness(
      Logic(),
      Logic(),
      Logic(),
      TypedLogicArray<_SerializerBeat, LogicValue>(
        [2, 2],
        _SerializerBeat.new,
        name: 'inputMatrix',
      ),
    );
    await matrixHarness.build();
    final matrixDirectory =
        Directory.systemTemp.createTempSync('rohd_hcl_typed_serializer_');
    final matrixPath = '${matrixDirectory.path}/typed_matrix_serializer.sv';
    try {
      File(matrixPath).writeAsStringSync(matrixHarness.dumpSystemVerilog());
      final result =
          Process.runSync('iverilog', ['-g2012', '-tnull', matrixPath]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    } finally {
      matrixDirectory.deleteSync(recursive: true);
    }
  });
}

class _TypedSerializerHarness extends Module {
  _TypedSerializerHarness(
    Logic clk,
    Logic reset,
    Logic enable,
    TypedLogicArray<_SerializerBeat, LogicValue> input,
  ) : super(definitionName: 'TypedSerializerHarness') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    enable = addInput('enable', enable);
    input = addTypedInput('inputBeats', input);
    final serializer = Serializer<_SerializerBeat, LogicValue>(
      input,
      clk: clk,
      reset: reset,
      enable: enable,
    );
    final output = addTypedOutput('serialized', _SerializerBeat.new);
    final serialized = serializer.serialized.scalar;
    output.opcode <= serialized.opcode;
    output.data <= serialized.data;
    addOutput('count', width: serializer.count.width) <= serializer.count;
    addOutput('done') <= serializer.done;
  }
}

class _TypedMatrixSerializerHarness extends Module {
  _TypedMatrixSerializerHarness(
    Logic clk,
    Logic reset,
    Logic enable,
    TypedLogicArray<_SerializerBeat, LogicValue> input,
  ) : super(definitionName: 'TypedMatrixSerializerHarness') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    enable = addInput('enable', enable);
    input = addTypedInput('inputMatrix', input);
    final serializer = Serializer<_SerializerBeat, LogicValue>(
      input,
      clk: clk,
      reset: reset,
      enable: enable,
    );
    final prototype = TypedLogicArray<_SerializerBeat, LogicValue>(
      [2],
      _SerializerBeat.new,
      name: 'serializedRow',
    );
    final output = addTypedOutput('serialized', prototype.clone);
    final serialized = serializer.serialized;
    for (var element = 0; element < output.arrayElements.length; element++) {
      output.arrayElements[element].opcode <=
          serialized.arrayElements[element].opcode;
      output.arrayElements[element].data <=
          serialized.arrayElements[element].data;
    }
    addOutput('count', width: serializer.count.width) <= serializer.count;
    addOutput('done') <= serializer.done;
  }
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
