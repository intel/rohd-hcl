// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// associative_model_miter_utils.dart
// Four-state stimulus and SystemC checks for associative model backends.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../systemc_test_utils.dart';
import '../backend_miter_utils.dart';

/// Seeded steps whose inputs, reset, and clock include X and Z values.
///
/// Each stimulus value contains unknown bits with probability
/// [unknownPercent]. One cycle drives an unknown clock and another an unknown
/// reset; each is followed by a reset cycle.
List<Map<String, Object>> fourStateMiterSteps(MiterDevice device,
    {int cycles = 60, int seed = 29, int unknownPercent = 30}) {
  final random = Random(seed);
  LogicValue unknownBits(int width) => LogicValue.ofString(
      List.generate(width, (_) => '01xz'[random.nextInt(4)]).join());
  Object value(int width) => random.nextInt(100) < unknownPercent
      ? unknownBits(width)
      : random.nextInt(1 << width);
  final glitch = cycles ~/ 3;
  final unknownReset = 2 * cycles ~/ 3;
  final steps = <Map<String, Object>>[];
  for (var cycle = 0; cycle < cycles; cycle++) {
    final reset = cycle == unknownReset
        ? LogicValue.x
        : cycle < 2 ||
                cycle == glitch + 1 ||
                cycle == unknownReset + 1 ||
                random.nextInt(20) == 0
            ? 1
            : 0;
    steps
      ..add({
        'clk': 0,
        'reset': reset,
        for (final entry in device.stimulus.entries)
          entry.key: value(entry.value),
      })
      ..add({'clk': 1});
    if (cycle == glitch) {
      steps.add({'clk': LogicValue.x});
    }
  }
  return steps;
}

/// Records [device]'s outputs after each of [steps] in the ROHD simulator.
Future<List<Vector>> recordMiterVectors(
    MiterDevice device, List<Map<String, Object>> steps) async {
  final vectors = <Vector>[];
  for (final (index, step) in steps.indexed) {
    Simulator.registerAction(1 + 10 * index, () {
      for (final input in step.entries) {
        device.input(input.key).put(input.value);
      }
      unawaited(Simulator.postTick.first.then((_) {
        vectors.add(Vector(step, {
          for (final output in device.outputs.entries)
            output.key: output.value.value,
        }));
      }));
    });
  }
  await Simulator.run();
  await Simulator.reset();
  return vectors;
}

String _bits(Object value, int width) =>
    (value is int ? LogicValue.ofInt(value, width) : value as LogicValue)
        .toString(includeWidth: false)
        .toUpperCase();

/// Runs [vectors] against the four-state SystemC model [source] of class
/// `Dut`, whose ports are named and sized by [description].
Future<void> checkFourStateModelSystemC(ComponentModelDescription description,
    String source, List<Vector> vectors) async {
  final widths = {...description.inputPorts, ...description.outputPorts};
  String type(int width) => width == 1 ? 'sc_logic' : 'sc_lv<$width>';
  final cpp = StringBuffer('''
#include <systemc>
#include "model.h"
#include <iostream>
#include <string>
using namespace sc_core;
using namespace sc_dt;
static std::string text(const sc_logic& value) {
  return std::string(1, value.to_char());
}
template<int W> static std::string text(const sc_lv<W>& value) {
  return value.to_string();
}
// Avoids SystemC's numeric-prefix parsing of strings such as "0XX".
template<int W> static sc_lv<W> bits(const char* text) {
  sc_lv<W> result;
  for(int i=0;i<W;++i) result[W-1-i]=sc_logic(text[i]);
  return result;
}
int sc_main(int, char**) {
''');
  for (final port in widths.entries) {
    cpp.writeln('sc_signal<${type(port.value)}> ${port.key};');
  }
  cpp.writeln('Dut dut("dut");');
  for (final port in widths.keys) {
    cpp.writeln('dut.$port($port);');
  }
  for (final (step, vector) in vectors.indexed) {
    for (final input in vector.inputValues.entries) {
      final width = widths[input.key]!;
      final bits = _bits(input.value as Object, width);
      cpp.writeln(width == 1
          ? "${input.key}=sc_logic('$bits');"
          : '${input.key}=bits<$width>("$bits");');
    }
    cpp.writeln('sc_start(1,SC_NS);');
    for (final output in vector.expectedOutputValues.entries) {
      final bits = _bits(output.value as Object, widths[output.key]!);
      cpp.writeln('if(text(${output.key}.read())!="$bits") {'
          ' std::cerr << "vector $step ${output.key}: " << '
          'text(${output.key}.read()) << " != $bits\\n"; return 1; }');
    }
  }
  cpp.writeln('return 0;\n}');
  if (!canRunSystemC()) {
    return;
  }
  final dir = Directory('build/associative_model_miter_${pid}_'
      '${DateTime.now().microsecondsSinceEpoch}');
  await dir.create(recursive: true);
  try {
    await File('${dir.path}/model.h').writeAsString(source);
    await File('${dir.path}/test.cpp').writeAsString(cpp.toString());
    final compile = await Process.run('g++', [
      '-std=c++17',
      ...systemCHeaderArguments,
      '${dir.path}/test.cpp',
      '-lsystemc',
      '-o',
      '${dir.path}/test'
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stdout}\n${compile.stderr}');
    final run = await Process.run('${dir.path}/test', []);
    expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
  } finally {
    await dir.delete(recursive: true);
  }
}

/// Selects the known outputs, which are the ones RTL defines identically in
/// ROHD and generated SystemVerilog.
Map<String, Object> knownOutputs(int step, Map<String, LogicValue> outputs) => {
      for (final output in outputs.entries)
        if (output.value.isValid) output.key: output.value.toInt(),
    };

/// Checks that [description] names and sizes exactly the ports of [module].
void expectModelPortsMatch(
    ComponentModelDescription description, Module module) {
  expect(description.inputPorts,
      {for (final port in module.inputs.entries) port.key: port.value.width});
  expect(description.outputPorts,
      {for (final port in module.outputs.entries) port.key: port.value.width});
}
