// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// icarus_test_utils.dart
// Table-driven Icarus replay for large packed test traces.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:async';
import 'dart:io';

import 'package:rohd/rohd.dart';
// ROHD exposes these test APIs through its implementation library.
// ignore: implementation_imports
import 'package:rohd/src/utilities/simcompare.dart' show SimCompare, Vector;
import 'package:rohd_hcl/src/memory/behavioral/memory_value_codec.dart';
import 'package:rohd_hcl/src/test/optional_tool_test_utils.dart';
import 'package:test/test.dart';

final _toolAvailability = <String, bool>{};
SystemVerilogSynthesizerConfiguration? _icarusConfiguration;

SystemVerilogSynthesizerConfiguration get _supportedIcarusConfiguration {
  if (_icarusConfiguration case final configuration?) {
    return configuration;
  }
  final directory = Directory.systemTemp.createTempSync('hcl_icarus_enum_');
  try {
    final probe = File('${directory.path}/hcl_enum_cast_probe.sv')
      ..writeAsStringSync('''
module enum_cast_probe(input logic clk, input logic [1:0] bits);
  typedef enum logic [1:0] { zero = 0, one = 1 } state_t;
  state_t state;
  state_t cast_state;
  assign cast_state = state_t'(bits);
  always_ff @(posedge clk) state <= bits;
endmodule
''');
    final result = Process.runSync(
        'iverilog', ['-g2012', '-o', '${directory.path}/probe', probe.path]);
    final diagnostics = '${result.stdout}\n${result.stderr}';
    if (result.exitCode != 0 &&
        !diagnostics
            .contains('sorry: This cast operation is not yet supported') &&
        !diagnostics.contains('This assignment requires an explicit cast')) {
      fail('Icarus enum capability probe failed:\n$diagnostics');
    }
    if (result.exitCode != 0) {
      final packedProbe = File('${directory.path}/hcl_packed_probe.sv')
        ..writeAsStringSync('''
module packed_probe(input logic [1:0] bits);
  logic [1:0] state;
  assign state = bits;
endmodule
''');
      final packedResult = Process.runSync('iverilog',
          ['-g2012', '-o', '${directory.path}/probe', packedProbe.path]);
      if (packedResult.exitCode != 0) {
        fail('Icarus packed capability probe failed:\n'
            '${packedResult.stdout}\n${packedResult.stderr}');
      }
    }
    return _icarusConfiguration = SystemVerilogSynthesizerConfiguration(
        generateEnums: result.exitCode == 0);
  } finally {
    directory.deleteSync(recursive: true);
  }
}

bool get _icarusRequired =>
    Platform.environment['ROHD_REQUIRE_IVERILOG'] == '1' ||
    Platform.environment['CI'] == 'true';

bool _existsOnPath(String executable) {
  final names = [
    executable,
    if (Platform.isWindows)
      for (final extension
          in (Platform.environment['PATHEXT'] ?? '.EXE;.BAT;.CMD;.COM')
              .split(';'))
        '$executable$extension',
  ];
  final paths = (Platform.environment['PATH'] ?? '')
      .split(Platform.isWindows ? ';' : ':');
  return paths.any((path) => names.any((name) =>
      FileSystemEntity.typeSync(
          path.isEmpty ? name : '$path${Platform.pathSeparator}$name',
          followLinks: false) !=
      FileSystemEntityType.notFound));
}

String? _icarusUnavailable({bool buildOnly = false}) {
  String? reason;
  if (Platform.environment['ROHD_SKIP_IVERILOG'] == '1') {
    reason = 'Icarus checks disabled by ROHD_SKIP_IVERILOG=1.';
  } else {
    for (final tool in ['iverilog', if (!buildOnly) 'vvp']) {
      final available = _toolAvailability.putIfAbsent(tool, () {
        try {
          final result = Process.runSync(tool, ['-V']);
          if (result.exitCode != 0) {
            fail('$tool failed its availability check:\n'
                '${result.stdout}\n${result.stderr}');
          }
          return true;
        } on ProcessException catch (error) {
          if (error.errorCode != 2 &&
              !(Platform.isWindows && error.errorCode == 3)) {
            rethrow;
          }
          if (_existsOnPath(tool)) {
            rethrow;
          }
          return false;
        }
      });
      if (!available) {
        reason = 'Icarus executable not found: $tool.';
        break;
      }
    }
  }
  return reason;
}

/// Whether Icarus is available without marking the current test skipped.
bool get isIcarusAvailable => _icarusUnavailable() == null;

/// Whether Icarus can run in the current test.
///
/// [buildOnly] permits compilation when `vvp` is unavailable.
bool canRunIcarus({bool buildOnly = false}) =>
    _canRunIcarus(buildOnly: buildOnly);

bool _canRunIcarus({bool buildOnly = false}) {
  final reason = _icarusUnavailable(buildOnly: buildOnly);
  if (reason == null) {
    return true;
  }
  if (_icarusRequired) {
    fail(reason);
  }
  markOptionalToolTestSkipped(reason);
  return false;
}

/// Checks [vectors] with Icarus when the optional tool is available.
void checkIverilogVector(
  Module dut,
  List<Vector> vectors, {
  String? moduleName,
  bool dontDeleteTmpFiles = false,
  bool dumpWaves = false,
  List<String> iverilogExtraArgs = const [],
  bool allowWarnings = false,
  bool maskKnownWarnings = true,
  bool enableChecking = true,
  bool buildOnly = false,
  SystemVerilogSynthesizerConfiguration? synthesizerConfiguration,
}) {
  if (_canRunIcarus(buildOnly: buildOnly)) {
    // ROHD 0.7.6 masks only the older "not currently supported" spelling.
    final warning = RegExp(r'sorry: constant selects in always_\* processes '
        r'are not fully supported \(the process will be sensitive to all bits');
    runZoned(
      () => SimCompare.checkIverilogVector(dut, vectors,
          moduleName: moduleName,
          dontDeleteTmpFiles: dontDeleteTmpFiles,
          dumpWaves: dumpWaves,
          iverilogExtraArgs: iverilogExtraArgs,
          allowWarnings: allowWarnings,
          maskKnownWarnings: maskKnownWarnings,
          enableChecking: enableChecking,
          buildOnly: buildOnly,
          synthesizerConfiguration:
              synthesizerConfiguration ?? _supportedIcarusConfiguration),
      zoneSpecification: ZoneSpecification(print: (self, parent, zone, line) {
        final lines = line.split('\n');
        final ignored =
            lines.where((line) => maskKnownWarnings && warning.hasMatch(line));
        final remaining = lines
            .where((line) => !maskKnownWarnings || !warning.hasMatch(line));
        if (ignored.isNotEmpty) {
          printOnFailure(ignored.join('\n'));
        }
        if (remaining.isNotEmpty) {
          parent.print(zone, remaining.join('\n'));
        }
      }),
    );
  }
}

/// Replays [vectors] against [dut]'s packed inputs and outputs in Icarus.
///
/// Omitted drives retain their previous value. Omitted expectations are not
/// checked, but explicit X and Z bits must match exactly.
Future<void> checkPackedIcarusVectors(Module dut, List<Vector> vectors) async {
  if (vectors.isEmpty) {
    throw ArgumentError.value(vectors, 'vectors', 'A trace cannot be empty.');
  }
  if (!_canRunIcarus()) {
    return;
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
${dut.dumpSystemVerilog(configuration: _supportedIcarusConfiguration)}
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
