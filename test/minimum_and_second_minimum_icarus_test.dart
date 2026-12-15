// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// minimum_and_second_minimum_icarus_test.dart
// Generated-SystemVerilog comparison for minimum-pair reduction.
//
// 2026 September 19
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart' show checkIverilogVector;
import 'package:rohd_hcl/src/dataflow/selection/minimum_and_second_minimum.dart';
import 'package:test/test.dart';

void main() {
  setUp(() async {
    await Simulator.reset();
  });

  tearDown(() async {
    await Simulator.reset();
  });

  test('minimum pair matches Icarus', () async {
    final values = [
      for (var index = 0; index < 4; index++)
        Logic(name: 'value$index', width: 4),
    ];
    final dut = MinimumAndSecondMinimum(values);
    await dut.build();
    checkIverilogVector(
      dut,
      [
        Vector(
          {'value0': 7, 'value1': 2, 'value2': 5, 'value3': 4},
          {'minimum': 2, 'secondMinimum': 4, 'minimumIndex': 1},
        ),
        Vector(
          {'value0': 3, 'value1': 3, 'value2': 6, 'value3': 9},
          {'minimum': 3, 'secondMinimum': 3, 'minimumIndex': 0},
        ),
      ],
    );
  });
}
