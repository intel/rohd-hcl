// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_benchmark_case.dart
// Shared checked memory benchmark boundaries and empty harnesses.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A checked workload with identical public ports across implementations.
abstract class MemoryBenchmarkCase extends Module {
  /// The behavioral leaf exported independently from this wrapper.
  Object? modelCandidate;

  /// Native model input name to benchmark input name.
  final modelInputs = <String, String>{};

  /// Native model output name to benchmark output name.
  final modelOutputs = <String, String>{};

  /// Payload outputs interpreted only while validity is high (`!name`: low).
  final outputValidity = <String, String>{};

  /// Pulsed request-valid inputs whose transfers must never be backpressured.
  final requiredReady = <String, String>{};

  /// Input clocks toggled every cycle.
  final clocks = <String>['clk'];

  /// Whether this workload has a cycle-equivalent RTL implementation.
  bool get hasRtl => true;

  /// Adds a top-level input without an external source.
  Logic pin(String name, {int width = 1}) =>
      addInput(name, Logic(width: width), width: width);

  /// Records a model's port mapping.
  void mapPorts(Map<String, String> inputs, Map<String, String> outputs) {
    modelInputs.addAll(inputs);
    modelOutputs.addAll(outputs);
  }

  /// Drives controls for a cycle, excluding clocks.
  Map<String, int> stimulus(int cycle, int size);

  /// The clock levels for a phase (setup, rising edge, falling edge).
  Map<String, int> clockValues(int cycle, int phase) => {
        for (final clock in clocks) clock: phase == 1 ? 1 : 0,
      };

  /// Rejects benchmark traffic that would drop a ready/valid request.
  void validateFrame(Map<String, int> frame) {
    if (frame['clk'] != 1 || frame['reset'] == 1) {
      return;
    }
    for (final entry in requiredReady.entries) {
      if (frame[entry.key] == 1 &&
          output(entry.value).value != LogicValue.one) {
        throw StateError('Benchmark request ${entry.key} is backpressured.');
      }
    }
  }

  /// Returns a binary, validity-normalized output sample.
  List<String> sample() => [
        for (final entry in outputs.entries)
          if (outputValidity[entry.key] case final valid?)
            if (output(valid.startsWith('!') ? valid.substring(1) : valid)
                    .value ==
                (valid.startsWith('!') ? LogicValue.zero : LogicValue.one))
              MemoryValueCodec.binary(entry.value.value).toLowerCase()
            else
              '0' * entry.value.width
          else
            MemoryValueCodec.binary(entry.value.value).toLowerCase(),
      ];
}

/// A port- and vector-matched harness without a memory component.
class EmptyMemoryBenchmarkCase extends MemoryBenchmarkCase {
  /// Recreates only the original boundary, driving all outputs to zero.
  EmptyMemoryBenchmarkCase(Map<String, Object?> boundary) {
    final inputs = Map<String, int>.from(boundary['inputs']! as Map);
    final outputs = Map<String, int>.from(boundary['outputs']! as Map);
    for (final entry in inputs.entries) {
      pin(entry.key, width: entry.value);
    }
    for (final entry in outputs.entries) {
      addOutput(entry.key, width: entry.value) <= Const(0, width: entry.value);
    }
    mapPorts({for (final name in inputs.keys) name: name},
        {for (final name in outputs.keys) name: name});
    outputValidity
        .addAll(Map<String, String>.from(boundary['output_validity']! as Map));
  }

  @override
  Map<String, int> stimulus(int cycle, int size) =>
      throw UnsupportedError('Empty harnesses replay recorded inputs.');
}
