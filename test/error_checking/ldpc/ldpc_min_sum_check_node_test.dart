// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ldpc_min_sum_check_node_test.dart
// Directed min-sum check-node regressions in Dart and generated RTL.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick and Copilot

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/test/icarus_test_utils.dart'
    show checkPackedIcarusVectors;
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('excludes each slot, respects ties and the active mask, and saturates',
      () async {
    await _check(LdpcMinSumCheckNode(_inputs(), activeMask: Logic(width: 4)), [
      _vector([-3, 5, -12, 9], 0xf, [-5, 3, -3, 3]),
      _vector([-2, 2, 7, -9], 0xf, [-2, 2, 2, -2]),
      _vector([-8, 1, 0, 6], 0x9, [6, 0, 0, -8]),
      _vector([-16, -16, 5, 0], 0x7, [-5, -5, 15, 0]),
      _vector([-16, -16, 1, 0], 0x3, [-16, -16, 0, 0]),
      _vector([-8, 1, 0, 6], 0x1, null),
      _vector([-8, 1, 0, 6], 0x0, [0, 0, 0, 0]),
    ]);
  });

  test('rounds normalized magnitudes down before subtracting the offset',
      () async {
    await _check(
      LdpcMinSumCheckNode(
        _inputs(),
        activeMask: Logic(width: 4),
        normalizationNumerator: 3,
        normalizationShift: 2,
        offset: 1,
      ),
      [
        _vector([-4, 9, -6, 3], 0xf, [-1, 1, -1, 2]),
        _vector([-1, 13, -2, 9], 0xf, [0, 0, 0, 0]),
        _vector([15, 0, -16, 0], 0x5, [-11, 0, 10, 0]),
      ],
    );
  });
}

const _width = 5;

List<Logic> _inputs() => List.generate(4, (_) => Logic(width: _width));

Vector _vector(List<int> inputs, int mask, List<int>? outputs) => Vector({
      for (final (slot, sample) in inputs.indexed)
        'variableMessage$slot': sample.toUnsigned(_width),
      'activeMask': mask,
    }, {
      'invalidActiveCount': mask == 0 || mask.isPowerOfTwo ? 1 : 0,
      if (outputs != null)
        for (final (slot, sample) in outputs.indexed)
          'message$slot': sample.toUnsigned(_width),
    });

Future<void> _check(LdpcMinSumCheckNode dut, List<Vector> vectors) async {
  await dut.build();
  await SimCompare.checkFunctionalVector(dut, vectors);
  await checkPackedIcarusVectors(dut, vectors);
}
