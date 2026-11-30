// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// backend_miter_utils.dart
// Shared helpers comparing behavioral models with RTL across backends.
//
// 2026 November 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../systemc_test_utils.dart';

/// A design under test exposed through scalar `clk`, `reset`, and stimulus
/// ports.
abstract class MiterDevice extends Module {
  /// Stimulus inputs other than `clk` and `reset`, with their widths.
  final Map<String, int> stimulus = {};

  /// Creates a device whose name is also its definition name.
  MiterDevice(String name) : super(name: name, definitionName: name) {
    addInput('clk', Logic());
    addInput('reset', Logic());
  }

  /// The registered clock.
  Logic get clk => input('clk');

  /// The registered reset.
  Logic get reset => input('reset');

  /// Registers a randomized stimulus input.
  Logic stimulate(String name, int width) {
    stimulus[name] = width;
    return addInput(name, Logic(width: width), width: width);
  }

  /// Exposes [signal] as an observed output.
  void observe(String name, Logic signal) =>
      addOutput(name, width: signal.width) <= signal;
}

/// Seeded steps: [resetCycles] of reset, then random inputs on each cycle.
List<Map<String, int>> randomMiterSteps(MiterDevice device,
    {int cycles = 40, int resetCycles = 2, int seed = 17}) {
  final random = Random(seed);
  final steps = <Map<String, int>>[];
  for (var cycle = 0; cycle < cycles + resetCycles; cycle++) {
    final inputs = {
      'reset': cycle < resetCycles ? 1 : 0,
      for (final entry in device.stimulus.entries)
        entry.key: random.nextInt(1 << entry.value),
    };
    steps
      ..add({'clk': 0, ...inputs})
      ..add({'clk': 1});
  }
  return steps;
}

/// Records [device]'s outputs after each step, with [SimCompare] timing.
///
/// [select] chooses which observed outputs a step's vector checks; by default
/// every output is checked, with unknown values compared as unknown.
Future<List<Vector>> goldenMiterVectors(
  MiterDevice device,
  List<Map<String, int>> steps, {
  Map<String, Object> Function(int step, Map<String, LogicValue> outputs)?
      select,
}) async {
  final vectors = <Vector>[];
  for (final (index, step) in steps.indexed) {
    Simulator.registerAction(1 + 10 * index, () {
      for (final input in step.entries) {
        device.input(input.key).put(input.value);
      }
      unawaited(Simulator.postTick.first.then((_) {
        final outputs = {
          for (final output in device.outputs.entries)
            output.key: output.value.value,
        };
        vectors.add(Vector(
            step,
            select?.call(index, outputs) ??
                {
                  for (final output in outputs.entries)
                    output.key: output.value.isValid
                        ? output.value.toInt()
                        : output.value,
                }));
      }));
    });
  }
  await Simulator.run();
  await Simulator.reset();
  return vectors;
}

/// Runs [vectors] against a two-state SystemC hierarchy of [device] whose
/// [select]ed leaves use their behavioral models.
Future<void> checkMiterSystemC(MiterDevice device, List<Vector> vectors,
    {required BehavioralSystemCSelector select}) async {
  final hierarchy = generateBehavioralSystemCHierarchy(
    device,
    select: select,
    unknownOutputs: SystemCUnknownOutputPolicy.zeroUntilReset,
  );
  final cpp = StringBuffer('''
#include "model.h"
#include <iostream>
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
''');
  for (final port in {...device.inputs, ...device.outputs}.entries) {
    final width = port.value.width;
    cpp.writeln('sc_signal<${width == 1 ? 'bool' : 'sc_uint<$width>'}> '
        '${port.key};');
  }
  cpp.writeln('${hierarchy.topClassName} dut("dut");');
  for (final port in [...device.inputs.keys, ...device.outputs.keys]) {
    cpp.writeln('dut.$port($port);');
  }
  for (final (step, vector) in vectors.indexed) {
    for (final input in vector.inputValues.entries) {
      cpp.writeln('${input.key}=${input.value};');
    }
    cpp.writeln('sc_start(1,SC_NS);');
    for (final output in vector.expectedOutputValues.entries) {
      if (output.value is! int) {
        continue;
      }
      cpp.writeln('if(${output.key}.read()!=${output.value}) {'
          ' std::cerr << "vector $step ${output.key}: " << '
          '${output.key}.read() << "\\n"; return 1; }');
    }
  }
  cpp.writeln('return 0;\n}');
  if (!canRunSystemC()) {
    return;
  }
  final dir = await Directory.systemTemp.createTemp('backend_miter_');
  try {
    await File('${dir.path}/model.h').writeAsString(hierarchy.source);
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

/// Checks [model] against vectors recorded from [rtl] in Dart, Icarus, and a
/// SystemC hierarchy with [select]ed behavioral leaves.
Future<void> checkBackendMiter({
  required MiterDevice rtl,
  required MiterDevice Function() model,
  required BehavioralSystemCSelector select,
  Map<String, Object> Function(int step, Map<String, LogicValue> outputs)?
      expectations,
  void Function(MiterDevice built)? verify,
  int cycles = 40,
}) async {
  await rtl.build();
  final vectors = await goldenMiterVectors(
      rtl, randomMiterSteps(rtl, cycles: cycles),
      select: expectations);
  expect(
      vectors.skip(4).any((vector) => vector.expectedOutputValues.values
          .any((value) => value is int && value != 0)),
      isTrue,
      reason: 'The stimulus must produce nonzero responses.');
  SimCompare.checkIverilogVector(rtl, vectors);
  await Simulator.reset();

  final behavioral = model();
  await behavioral.build();
  verify?.call(behavioral);
  await SimCompare.checkFunctionalVector(behavioral, vectors);
  SimCompare.checkIverilogVector(behavioral, vectors);
  await checkMiterSystemC(behavioral, vectors, select: select);
}
