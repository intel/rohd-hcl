// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// minimum_and_second_minimum_test.dart
// Tests for indexed minimum and second-minimum reduction.
//
// 2026 September 19
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/selection/minimum_and_second_minimum.dart';
import 'package:test/test.dart';

void main() {
  setUp(() async {
    await Simulator.reset();
  });

  tearDown(() async {
    await Simulator.reset();
  });

  test('finds ordered minima and preserves duplicate values', () async {
    final values = [
      for (var index = 0; index < 4; index++)
        Logic(name: 'value$index', width: 4),
    ];
    final dut = MinimumAndSecondMinimum(values);
    await dut.build();
    final vectors = [
      (
        inputs: {'value0': 7, 'value1': 2, 'value2': 5, 'value3': 4},
        outputs: {'minimum': 2, 'secondMinimum': 4, 'minimumIndex': 1},
      ),
      (
        inputs: {'value0': 3, 'value1': 3, 'value2': 6, 'value3': 9},
        outputs: {'minimum': 3, 'secondMinimum': 3, 'minimumIndex': 0},
      ),
      (
        inputs: {'value0': 15, 'value1': 15, 'value2': 15, 'value3': 15},
        outputs: {'minimum': 15, 'secondMinimum': 15, 'minimumIndex': 0},
      ),
    ];

    unawaited(Simulator.run());
    for (final vector in vectors) {
      for (final entry in vector.inputs.entries) {
        dut.input(entry.key).inject(entry.value);
      }
      await Simulator.tick();
      for (final entry in vector.outputs.entries) {
        expect(
          dut.output(entry.key).value.toInt(),
          entry.value,
          reason: '$vector',
        );
      }
    }
    await Simulator.endSimulation();
  });

  test('rejects fewer than two candidates', () {
    expect(
      () => MinimumAndSecondMinimum([Logic(width: 4)]),
      throwsArgumentError,
    );
  });
}
