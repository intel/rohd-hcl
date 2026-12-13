// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// icarus_test_utils.dart
// Table-driven Icarus replay for large packed test traces.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

/// Replays [vectors] against [dut]'s packed inputs and outputs in Icarus.
///
/// Omitted drives retain their previous value. Omitted expectations are not
/// checked, but explicit X and Z bits must match exactly.
Future<void> checkPackedIcarusVectors(Module dut, List<Vector> vectors) async {
  if (vectors.isEmpty) {
    throw ArgumentError.value(vectors, 'vectors', 'A trace cannot be empty.');
  }
  final ports = [
    for (final (isInput, entries) in [(true, dut.inputs), (false, dut.outputs)])
      for (final port in entries.entries)
        if (port.value.width != 0)
          (name: port.key, signal: port.value, isInput: isInput),
  ];
  final declarations = StringBuffer();
  final drives = StringBuffer();
  final checks = StringBuffer();
  var offset = 0;
  for (final (:name, :signal, :isInput) in ports) {
    if (signal is TypedLogicArray<Logic, Object?> &&
        signal.numUnpackedDimensions > 0) {
      throw ArgumentError('Icarus table replay needs a packed port: $name.');
    }
    final end = offset + signal.width - 1;
    final present = 'rows[step][${end + 1}]';
    final value = 'rows[step][$end:$offset]';
    final net = 'port_$name';
    declarations.writeln('  ${isInput ? 'logic' : 'wire'} '
        '[${signal.width - 1}:0] $net;');
    if (isInput) {
      drives.writeln('      if ($present) $net = $value;');
    } else {
      checks.write('''
      if ($present && $net !== $value)
        \$fatal(1, "step %0d $name: expected %b, got %b", step, $value, $net);
''');
    }
    offset = end + 2;
  }

  final rows = StringBuffer();
  for (final vector in vectors) {
    vector.inputValues.keys.forEach(dut.input);
    vector.expectedOutputValues.keys.forEach(dut.output);
    rows.write('1'); // Detect a missing or truncated memory file.
    for (final (:name, :signal, :isInput) in ports.reversed) {
      final values = isInput ? vector.inputValues : vector.expectedOutputValues;
      if (!values.containsKey(name)) {
        rows.write('0${'0' * signal.width}');
      } else {
        final value = LogicValue.of(values[name], width: signal.width);
        rows.write('1${MemoryValueCodec.binary(value)}');
      }
    }
    rows.writeln();
  }

  final connections =
      ports.map((port) => '.${port.name}(port_${port.name})').join(', ');
  final completed = 'Checked ${vectors.length} packed vectors';
  final dir = await Directory.systemTemp.createTemp('hcl_icarus_vectors_');
  try {
    await File('${dir.path}/trace.mem').writeAsString(rows.toString());
    await File('${dir.path}/design.sv').writeAsString('''
${dut.dumpSystemVerilog()}
module hcl_vector_replay;
$declarations
  logic [$offset:0] rows [0:${vectors.length - 1}];
  ${dut.definitionName} dut($connections);
  initial begin
    \$readmemb("trace.mem", rows);
    #1;
    for (int step = 0; step < ${vectors.length}; ++step) begin
      if (rows[step][$offset] !== 1'b1)
        \$fatal(1, "missing vector %0d", step);
$drives
      #2;
$checks
      #8;
    end
    \$display("$completed");
    \$finish;
  end
endmodule
''');
    final compile = await Process.run('iverilog',
        ['-g2012', '-s', 'hcl_vector_replay', '-o', 'test', 'design.sv'],
        workingDirectory: dir.path);
    final diagnostics = '${compile.stdout}\n${compile.stderr}';
    expect(compile.exitCode, 0, reason: diagnostics);
    expect(diagnostics,
        isNot(matches(RegExp('error|unable|warning', caseSensitive: false))),
        reason: diagnostics);
    final run = await Process.run('vvp', ['test'], workingDirectory: dir.path);
    expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
    expect(run.stdout, contains(completed), reason: '${run.stderr}');
  } finally {
    await dir.delete(recursive: true);
  }
}
