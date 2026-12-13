// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// associative_model_miter_utils.dart
// Four-state stimulus and SystemC checks for associative model backends.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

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
