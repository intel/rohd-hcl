// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_return_coalescer_simcompare_test.dart
// Compares return coalescing timing in functional and Icarus RTL simulation.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('coalescer matches RTL while releasing and accepting a return',
      () async {
    final coalescer = CreditReturnCoalescer(
        clk: Logic(),
        reset: Logic(),
        creditReturned: Logic(),
        releaseReady: Logic(),
        maximumPending: 4,
        maximumBatch: 2);
    await coalescer.build();

    final vectors = [
      Vector(
          {'clk': 0, 'reset': 1, 'creditReturned': 0, 'releaseReady': 0}, {}),
      Vector(
          {'clk': 1, 'reset': 1, 'creditReturned': 0, 'releaseReady': 0}, {}),
      Vector({'clk': 0, 'reset': 0, 'creditReturned': 1, 'releaseReady': 0},
          {'pending': 0, 'releaseValid': 0, 'releaseCount': 0, 'overflow': 0}),
      Vector(
          {'clk': 1, 'reset': 0, 'creditReturned': 1, 'releaseReady': 0}, {}),
      Vector({'clk': 0, 'reset': 0, 'creditReturned': 1, 'releaseReady': 0},
          {'pending': 1, 'releaseValid': 1, 'releaseCount': 1, 'overflow': 0}),
      Vector(
          {'clk': 1, 'reset': 0, 'creditReturned': 1, 'releaseReady': 0}, {}),
      Vector({'clk': 0, 'reset': 0, 'creditReturned': 1, 'releaseReady': 0},
          {'pending': 2, 'releaseValid': 1, 'releaseCount': 2, 'overflow': 0}),
      Vector(
          {'clk': 1, 'reset': 0, 'creditReturned': 1, 'releaseReady': 0}, {}),
      Vector({'clk': 0, 'reset': 0, 'creditReturned': 1, 'releaseReady': 1},
          {'pending': 3, 'releaseValid': 1, 'releaseCount': 2, 'overflow': 0}),
      Vector(
          {'clk': 1, 'reset': 0, 'creditReturned': 1, 'releaseReady': 1}, {}),
      Vector({'clk': 0, 'reset': 0, 'creditReturned': 0, 'releaseReady': 1},
          {'pending': 2, 'releaseValid': 1, 'releaseCount': 2, 'overflow': 0}),
    ];

    await SimCompare.checkFunctionalVector(coalescer, vectors);
    checkIverilogVector(coalescer, vectors);
  });

  test('maximum batch comparison does not wrap in RTL', () async {
    final coalescer = CreditReturnCoalescer(
      clk: Logic(),
      reset: Logic(),
      creditReturned: Logic(),
      releaseReady: Logic(),
      maximumPending: 3,
      maximumBatch: 3,
    );
    await coalescer.build();

    final vectors = [
      Vector(
        {'clk': 0, 'reset': 1, 'creditReturned': 0, 'releaseReady': 0},
        {},
      ),
      Vector(
        {'clk': 1, 'reset': 1, 'creditReturned': 0, 'releaseReady': 0},
        {},
      ),
      Vector(
        {'clk': 0, 'reset': 0, 'creditReturned': 1, 'releaseReady': 0},
        {'pending': 0, 'releaseCount': 0, 'overflow': 0},
      ),
      Vector(
        {'clk': 1, 'reset': 0, 'creditReturned': 1, 'releaseReady': 0},
        {},
      ),
      Vector(
        {'clk': 0, 'reset': 0, 'creditReturned': 0, 'releaseReady': 0},
        {'pending': 1, 'releaseCount': 1, 'overflow': 0},
      ),
    ];

    await SimCompare.checkFunctionalVector(coalescer, vectors);
    checkIverilogVector(coalescer, vectors);
  });
}
