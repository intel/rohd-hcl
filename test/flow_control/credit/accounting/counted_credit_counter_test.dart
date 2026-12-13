// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// counted_credit_counter_test.dart
// Tests counted credit accounting behavior and RTL parity.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('reject policy preserves counted credit bounds in RTL', () async {
    final counter = CountedCreditCounter(
        clk: Logic(),
        reset: Logic(),
        debitCount: Logic(width: 3),
        creditReturnCount: Logic(width: 3),
        maximumCredits: 4,
        initialCredits: 2);
    await counter.build();

    final vectors = [
      Vector(
          {'clk': 0, 'reset': 1, 'debitCount': 0, 'creditReturnCount': 0}, {}),
      Vector(
          {'clk': 1, 'reset': 1, 'debitCount': 0, 'creditReturnCount': 0}, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'debitCount': 3,
        'creditReturnCount': 0
      }, {
        'count': 2,
        'acceptedDebitCount': 0,
        'acceptedReturnCount': 0,
        'underflow': 1,
        'overflow': 0
      }),
      Vector(
          {'clk': 1, 'reset': 0, 'debitCount': 3, 'creditReturnCount': 0}, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'debitCount': 0,
        'creditReturnCount': 3
      }, {
        'count': 2,
        'acceptedDebitCount': 0,
        'acceptedReturnCount': 0,
        'underflow': 0,
        'overflow': 1
      }),
      Vector(
          {'clk': 1, 'reset': 0, 'debitCount': 0, 'creditReturnCount': 3}, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'debitCount': 2,
        'creditReturnCount': 4
      }, {
        'count': 2,
        'acceptedDebitCount': 2,
        'acceptedReturnCount': 4,
        'underflow': 0,
        'overflow': 0
      }),
      Vector(
          {'clk': 1, 'reset': 0, 'debitCount': 2, 'creditReturnCount': 4}, {}),
      Vector({'clk': 0, 'reset': 0, 'debitCount': 4, 'creditReturnCount': 0},
          {'count': 4, 'full': 1, 'empty': 0}),
      Vector(
          {'clk': 1, 'reset': 0, 'debitCount': 4, 'creditReturnCount': 0}, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'debitCount': 1,
        'creditReturnCount': 1
      }, {
        'count': 0,
        'available': 0,
        'acceptedDebitCount': 0,
        'acceptedReturnCount': 1,
        'underflow': 1,
        'overflow': 0
      }),
      Vector(
          {'clk': 1, 'reset': 0, 'debitCount': 1, 'creditReturnCount': 1}, {}),
      Vector({'clk': 0, 'reset': 0, 'debitCount': 0, 'creditReturnCount': 0},
          {'count': 1, 'available': 1, 'full': 0, 'empty': 0})
    ];

    await SimCompare.checkFunctionalVector(counter, vectors);
    SimCompare.checkIverilogVector(counter, vectors);
  });

  test('saturating policy applies the bounded portion', () async {
    final counter = CountedCreditCounter(
        clk: Logic(),
        reset: Logic(),
        debitCount: Logic(width: 3),
        creditReturnCount: Logic(width: 3),
        maximumCredits: 4,
        initialCredits: 2,
        violationPolicy: CountedCreditViolationPolicy.saturate);
    await counter.build();

    final vectors = [
      Vector(
          {'clk': 0, 'reset': 1, 'debitCount': 0, 'creditReturnCount': 0}, {}),
      Vector(
          {'clk': 1, 'reset': 1, 'debitCount': 0, 'creditReturnCount': 0}, {}),
      Vector({'clk': 0, 'reset': 0, 'debitCount': 3, 'creditReturnCount': 0},
          {'count': 2, 'acceptedDebitCount': 2, 'underflow': 1, 'overflow': 0}),
      Vector(
          {'clk': 1, 'reset': 0, 'debitCount': 3, 'creditReturnCount': 0}, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'debitCount': 0,
        'creditReturnCount': 5
      }, {
        'count': 0,
        'acceptedReturnCount': 4,
        'underflow': 0,
        'overflow': 1
      }),
      Vector(
          {'clk': 1, 'reset': 0, 'debitCount': 0, 'creditReturnCount': 5}, {}),
      Vector({'clk': 0, 'reset': 0, 'debitCount': 0, 'creditReturnCount': 0},
          {'count': 4, 'full': 1})
    ];

    await SimCompare.checkFunctionalVector(counter, vectors);
    SimCompare.checkIverilogVector(counter, vectors);
  });

  test('atomic net policy allows a same-cycle returned credit', () async {
    final counter = CountedCreditCounter(
        clk: Logic(),
        reset: Logic(),
        debitCount: Logic(width: 2),
        creditReturnCount: Logic(width: 2),
        maximumCredits: 3,
        initialCredits: 0,
        sameCyclePolicy: CreditSameCyclePolicy.atomicNet);
    await counter.build();

    final vectors = [
      Vector(
          {'clk': 0, 'reset': 1, 'debitCount': 0, 'creditReturnCount': 0}, {}),
      Vector(
          {'clk': 1, 'reset': 1, 'debitCount': 0, 'creditReturnCount': 0}, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'debitCount': 1,
        'creditReturnCount': 1
      }, {
        'count': 0,
        'acceptedDebitCount': 1,
        'acceptedReturnCount': 1,
        'underflow': 0,
        'overflow': 0
      }),
      Vector(
          {'clk': 1, 'reset': 0, 'debitCount': 1, 'creditReturnCount': 1}, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'debitCount': 2,
        'creditReturnCount': 1
      }, {
        'count': 0,
        'underflow': 1,
        'acceptedDebitCount': 0,
        'acceptedReturnCount': 0
      }),
    ];

    await SimCompare.checkFunctionalVector(counter, vectors);
    SimCompare.checkIverilogVector(counter, vectors);
  });

  test('reports the configured low-water credit threshold in RTL', () async {
    final counter = CountedCreditCounter(
        clk: Logic(),
        reset: Logic(),
        debitCount: Logic(width: 2),
        creditReturnCount: Logic(width: 2),
        maximumCredits: 4,
        initialCredits: 3,
        criticalThreshold: 2);
    await counter.build();

    final vectors = [
      Vector(
          {'clk': 0, 'reset': 1, 'debitCount': 0, 'creditReturnCount': 0}, {}),
      Vector(
          {'clk': 1, 'reset': 1, 'debitCount': 0, 'creditReturnCount': 0}, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'debitCount': 1,
        'creditReturnCount': 0
      }, {
        'count': 3,
        'critical': 0,
      }),
      Vector(
          {'clk': 1, 'reset': 0, 'debitCount': 1, 'creditReturnCount': 0}, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'debitCount': 0,
        'creditReturnCount': 1
      }, {
        'count': 2,
        'critical': 1,
      }),
      Vector(
          {'clk': 1, 'reset': 0, 'debitCount': 0, 'creditReturnCount': 1}, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'debitCount': 0,
        'creditReturnCount': 0
      }, {
        'count': 3,
        'critical': 0,
      }),
    ];

    await SimCompare.checkFunctionalVector(counter, vectors);
    SimCompare.checkIverilogVector(counter, vectors);
  });

  test('synchronous clear and bounded load take priority over events',
      () async {
    final counter = CountedCreditCounter(
        clk: Logic(),
        reset: Logic(),
        clear: Logic(),
        load: Logic(),
        loadValue: Logic(width: 3),
        debitCount: Logic(width: 2),
        creditReturnCount: Logic(width: 2),
        maximumCredits: 4,
        initialCredits: 2);
    await counter.build();

    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'clear': 0,
        'load': 0,
        'loadValue': 0,
        'debitCount': 0,
        'creditReturnCount': 0
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'clear': 0,
        'load': 0,
        'loadValue': 0,
        'debitCount': 0,
        'creditReturnCount': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'clear': 0,
        'load': 1,
        'loadValue': 3,
        'debitCount': 2,
        'creditReturnCount': 0
      }, {
        'count': 2,
        'acceptedDebitCount': 0,
        'underflow': 0,
        'loadOutOfRange': 0
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'clear': 0,
        'load': 1,
        'loadValue': 3,
        'debitCount': 2,
        'creditReturnCount': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'clear': 0,
        'load': 1,
        'loadValue': 7,
        'debitCount': 0,
        'creditReturnCount': 0
      }, {
        'count': 3,
        'loadOutOfRange': 1
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'clear': 0,
        'load': 1,
        'loadValue': 7,
        'debitCount': 0,
        'creditReturnCount': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'clear': 1,
        'load': 1,
        'loadValue': 1,
        'debitCount': 1,
        'creditReturnCount': 0
      }, {
        'count': 4,
        'acceptedDebitCount': 0
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'clear': 1,
        'load': 1,
        'loadValue': 1,
        'debitCount': 1,
        'creditReturnCount': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'clear': 0,
        'load': 0,
        'loadValue': 0,
        'debitCount': 0,
        'creditReturnCount': 0
      }, {
        'count': 2
      }),
    ];

    await SimCompare.checkFunctionalVector(counter, vectors);
    SimCompare.checkIverilogVector(counter, vectors);
  });

  test('consumes an accepted ready-valid counted return event', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final returns = ReadyAndValidInterface<CreditReturnEvent>(
        CreditReturnEvent(countWidth: 2));
    final counter = CountedCreditCounter(
        clk: clk,
        reset: reset,
        debitCount: Logic(width: 2),
        countedReturns: returns,
        maximumCredits: 3,
        initialCredits: 0);
    await counter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    counter.input('debitCount').inject(0);
    returns.valid.inject(1);
    returns.data.count.inject(2);
    returns.data.pool.inject(0);
    await clk.nextPosedge;
    expect(returns.ready.previousValue, LogicValue.zero);
    expect(counter.acceptedReturnCount.value, LogicValue.ofInt(0, 2));

    returns.valid.inject(0);
    returns.data.count.inject(0);
    reset.inject(0);

    returns.valid.inject(1);
    returns.data.count.inject(2);
    await clk.nextPosedge;
    expect(returns.ready.previousValue, LogicValue.one);
    expect(counter.count.value, LogicValue.ofInt(2, 2));

    returns.valid.inject(0);
    await Simulator.endSimulation();
  });
}
