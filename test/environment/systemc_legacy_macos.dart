// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// systemc_legacy_macos.dart
// Temporary SystemC vector runner for ROHD releases without macOS support.
//
// 2026 December 8
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

// ROHD's internal helpers must match the generated SystemC port names/types.
// ignore_for_file: invalid_use_of_internal_member

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/synthesizers/systemc/systemc_synthesis_result.dart';
import 'package:rohd/src/utilities/simcompare.dart' show Vector;
import 'package:test/test.dart';

/// Runs two-state vectors when an older ROHD cannot discover macOS SystemC.
bool checkLegacyMacOSSystemCVector(
    Module dut, List<Vector> vectors, List<String> compilerArguments) {
  final clocks = <String>{};
  for (final input in dut.inputs.entries) {
    if (clocks.isEmpty && (input.key == 'clk' || input.key.contains('clock'))) {
      clocks.add(input.key);
    }
  }
  final promoted = <String>{};
  for (final submodule in dut.subModules) {
    if (submodule is SimpleClockGenerator) {
      promoted.add(submodule.clk.name);
      clocks.add(submodule.clk.name);
    }
  }
  clocks.removeAll(vectors.expand((vector) => vector.inputValues.keys));

  final inputs = {
    for (final entry in dut.inputs.entries)
      if (!promoted.contains(entry.key) && !clocks.contains(entry.key))
        entry.key: entry.value.width,
    for (final entry in dut.inOuts.entries) entry.key: entry.value.width,
  };
  final outputs = {
    for (final entry in dut.outputs.entries) entry.key: entry.value.width,
    for (final entry in dut.inOuts.entries) entry.key: entry.value.width,
  };
  final ports = <String, int>{
    for (final entry in dut.inputs.entries) entry.key: entry.value.width,
    ...outputs,
    for (final name in promoted) name: 1,
  };
  final identifiers = {
    for (final (index, name) in ports.keys.indexed) name: 'hcl_signal_$index',
  };
  final source = StringBuffer('''
#include <systemc.h>
#include <fstream>
#include <iostream>
#include <string>
${SystemCService(dut, register: false).output}
int sc_main(int, char**) {
''');
  for (final port in ports.entries) {
    final identifier = identifiers[port.key]!;
    if (clocks.contains(port.key)) {
      source.writeln('  sc_clock $identifier("${port.key}", 10, SC_NS);');
    } else {
      source.writeln('  sc_signal<'
          '${SystemCSynthesisResult.systemCType(port.value)}> $identifier;');
    }
  }
  source.writeln(
      '  ${SystemCSynthesisResult.systemCIdentifier(dut.definitionName)} '
      'dut("dut");');
  for (final name in ports.keys) {
    source.writeln('  dut.${SystemCSynthesisResult.systemCIdentifier(name)}'
        '(${identifiers[name]});');
  }
  source.writeln('''
  std::ifstream trace("vectors.txt");
  if (!trace) { std::cerr << "Cannot open SystemC vectors\\n"; return 1; }
  sc_start(1, SC_NS);
  for (unsigned step = 0; step < ${vectors.length}; ++step) {
    bool present;
    std::string bits;
''');
  String value(int width) => width > 64
      ? 'sc_biguint<$width>(("0x" + bits).c_str())'
      : 'std::stoull(bits, nullptr, 16)';
  for (final entry in inputs.entries) {
    source
      ..writeln('    if (!(trace >> present >> bits)) return 2;')
      ..writeln('    if (present) ${identifiers[entry.key]}.write('
          '${value(entry.value)});');
  }
  source.writeln('    sc_start(2, SC_NS);');
  for (final entry in outputs.entries) {
    source.writeln('''
    if (!(trace >> present >> bits)) return 2;
    if (present && ${identifiers[entry.key]}.read() != ${value(entry.value)}) {
      std::cerr << "vector " << step << " ${entry.key}: got "
          << ${identifiers[entry.key]}.read() << ", expected " << bits << "\\n";
      return 1;
    }
''');
  }
  source.writeln('''
    sc_start(8, SC_NS);
  }
  return 0;
}
''');

  String sample(Map<String, dynamic> values, String name, int width) {
    if (!values.containsKey(name)) {
      return '0 0';
    }
    final bits = LogicValue.of(values[name], width: width);
    if (!bits.isValid) {
      throw ArgumentError('SystemC vectors require two-state values: $name.');
    }
    return '1 ${bits.toBigInt().toUnsigned(width).toRadixString(16)}';
  }

  final trace = StringBuffer();
  for (final vector in vectors) {
    for (final name in vector.expectedOutputValues.keys) {
      if (!outputs.containsKey(name)) {
        throw ArgumentError('Unknown SystemC output: $name.');
      }
    }
    trace.writeln([
      for (final entry in inputs.entries)
        sample(vector.inputValues, entry.key, entry.value),
      for (final entry in outputs.entries)
        sample(vector.expectedOutputValues, entry.key, entry.value),
    ].join(' '));
  }

  final dir = Directory.systemTemp.createTempSync('hcl_systemc_vector_');
  try {
    File('${dir.path}/test.cpp').writeAsStringSync(source.toString());
    File('${dir.path}/vectors.txt').writeAsStringSync(trace.toString());
    final compile = Process.runSync(
        'g++',
        [
          '-std=c++17',
          ...compilerArguments,
          'test.cpp',
          '-lsystemc',
          '-o',
          'test'
        ],
        workingDirectory: dir.path);
    expect(compile.exitCode, 0,
        reason: 'SystemC compilation failed:\n'
            '${compile.stdout}\n${compile.stderr}');
    final run = Process.runSync('./test', [],
        workingDirectory: dir.path,
        environment: {'SC_COPYRIGHT_MESSAGE': 'DISABLE'});
    expect(run.exitCode, 0,
        reason:
            'SystemC vector execution failed:\n${run.stdout}\n${run.stderr}');
    return true;
  } finally {
    dir.deleteSync(recursive: true);
  }
}
