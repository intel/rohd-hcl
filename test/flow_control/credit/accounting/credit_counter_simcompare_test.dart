// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_counter_simcompare_test.dart
// Compares credit-counter behavior in functional and Icarus RTL simulation.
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

  for (final capacity in [1, 2, 4]) {
    test('represents the exact full balance at capacity $capacity', () async {
      final counter = CreditCounter(
          clk: Logic(),
          reset: Logic(),
          debit: Logic(),
          creditReturn: Logic(),
          maximumCredits: capacity,
          initialCredits: capacity);
      await counter.build();
      final CreditPoolStatus status = counter;
      expect(status.maximumCredits, capacity);

      final vectors = [
        Vector({'clk': 0, 'reset': 1, 'debit': 0, 'creditReturn': 0}, {}),
        Vector({'clk': 1, 'reset': 1, 'debit': 0, 'creditReturn': 0}, {}),
        Vector({'clk': 0, 'reset': 0, 'debit': 1, 'creditReturn': 0},
            {'count': capacity, 'available': 1}),
        Vector({'clk': 1, 'reset': 0, 'debit': 1, 'creditReturn': 0}, {}),
        Vector({'clk': 0, 'reset': 0, 'debit': 0, 'creditReturn': 1},
            {'count': capacity - 1}),
        Vector({'clk': 1, 'reset': 0, 'debit': 0, 'creditReturn': 1}, {}),
        Vector({'clk': 0, 'reset': 0, 'debit': 0, 'creditReturn': 0},
            {'count': capacity, 'overflow': 0})
      ];

      await SimCompare.checkFunctionalVector(counter, vectors);
      checkIverilogVector(counter, vectors);
    });
  }

  test('credit counter matches RTL at capacity boundaries', () async {
    final counter = CreditCounter(
        clk: Logic(),
        reset: Logic(),
        debit: Logic(),
        creditReturn: Logic(),
        maximumCredits: 2,
        initialCredits: 2,
        criticalThreshold: 1);
    await counter.build();

    final vectors = [
      Vector({'clk': 0, 'reset': 1, 'debit': 0, 'creditReturn': 0}, {}),
      Vector({'clk': 1, 'reset': 1, 'debit': 0, 'creditReturn': 0}, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'debit': 1,
        'creditReturn': 1
      }, {
        'count': 2,
        'available': 1,
        'critical': 0,
        'underflow': 0,
        'overflow': 0
      }),
      Vector({
        'clk': 0,
        'reset': 0,
        'debit': 1,
        'creditReturn': 0
      }, {
        'count': 2,
        'available': 1,
        'critical': 0,
        'underflow': 0,
        'overflow': 0
      }),
      Vector({'clk': 1, 'reset': 0, 'debit': 1, 'creditReturn': 0}, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'debit': 1,
        'creditReturn': 0
      }, {
        'count': 1,
        'available': 1,
        'critical': 1,
        'underflow': 0,
        'overflow': 0
      }),
      Vector({'clk': 1, 'reset': 0, 'debit': 1, 'creditReturn': 0}, {}),
      Vector({'clk': 0, 'reset': 0, 'debit': 1, 'creditReturn': 0},
          {'count': 0, 'available': 0, 'underflow': 1, 'overflow': 0}),
      Vector({'clk': 0, 'reset': 0, 'debit': 0, 'creditReturn': 1},
          {'count': 0, 'available': 0, 'underflow': 0, 'overflow': 0}),
      Vector({'clk': 1, 'reset': 0, 'debit': 0, 'creditReturn': 1}, {}),
      Vector({'clk': 0, 'reset': 0, 'debit': 1, 'creditReturn': 1},
          {'count': 1, 'available': 1, 'underflow': 0, 'overflow': 0}),
      Vector({'clk': 1, 'reset': 0, 'debit': 1, 'creditReturn': 1}, {}),
      Vector({'clk': 0, 'reset': 0, 'debit': 0, 'creditReturn': 1},
          {'count': 1, 'available': 1, 'underflow': 0, 'overflow': 0}),
      Vector({'clk': 0, 'reset': 0, 'debit': 0, 'creditReturn': 1},
          {'count': 1, 'available': 1, 'underflow': 0, 'overflow': 0}),
      Vector({'clk': 1, 'reset': 0, 'debit': 0, 'creditReturn': 1}, {}),
      Vector({'clk': 0, 'reset': 0, 'debit': 1, 'creditReturn': 1},
          {'count': 2, 'available': 1, 'underflow': 0, 'overflow': 0}),
      Vector({'clk': 1, 'reset': 0, 'debit': 1, 'creditReturn': 1}, {}),
      Vector({'clk': 0, 'reset': 0, 'debit': 0, 'creditReturn': 0},
          {'count': 2, 'available': 1, 'underflow': 0, 'overflow': 0})
    ];

    await SimCompare.checkFunctionalVector(counter, vectors);
    checkIverilogVector(counter, vectors);
  });

  test('credit counter supports atomic net accounting and runtime load',
      () async {
    final counter = CreditCounter(
        clk: Logic(),
        reset: Logic(),
        clear: Logic(),
        load: Logic(),
        loadValue: Logic(width: 3),
        debit: Logic(),
        creditReturn: Logic(),
        maximumCredits: 3,
        initialCredits: 0,
        sameCyclePolicy: CreditSameCyclePolicy.atomicNet);
    await counter.build();

    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'clear': 0,
        'load': 0,
        'loadValue': 0,
        'debit': 0,
        'creditReturn': 0
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'clear': 0,
        'load': 0,
        'loadValue': 0,
        'debit': 0,
        'creditReturn': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'clear': 0,
        'load': 0,
        'loadValue': 0,
        'debit': 1,
        'creditReturn': 1
      }, {
        'count': 0,
        'underflow': 0,
        'overflow': 0,
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'clear': 0,
        'load': 0,
        'loadValue': 0,
        'debit': 1,
        'creditReturn': 1
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'clear': 0,
        'load': 1,
        'loadValue': 7,
        'debit': 1,
        'creditReturn': 0
      }, {
        'count': 0,
        'loadOutOfRange': 1,
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'clear': 0,
        'load': 1,
        'loadValue': 7,
        'debit': 1,
        'creditReturn': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'clear': 1,
        'load': 1,
        'loadValue': 1,
        'debit': 0,
        'creditReturn': 0
      }, {
        'count': 3,
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'clear': 1,
        'load': 1,
        'loadValue': 1,
        'debit': 0,
        'creditReturn': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'clear': 0,
        'load': 0,
        'loadValue': 0,
        'debit': 0,
        'creditReturn': 0
      }, {
        'count': 0,
      }),
    ];

    await SimCompare.checkFunctionalVector(counter, vectors);
    checkIverilogVector(counter, vectors);
  });
}
