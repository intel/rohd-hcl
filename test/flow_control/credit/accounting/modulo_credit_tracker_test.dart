// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// modulo_credit_tracker_test.dart
// Tests modulo cumulative advertised-limit accounting and RTL parity.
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
  tearDown(Simulator.reset);

  test('tracks cumulative limits across modulo wrap in RTL', () async {
    final tracker = ModuloCreditTracker(
        clk: Logic(),
        reset: Logic(),
        consumeCount: Logic(width: 4),
        updateValid: Logic(),
        advertisedLimit: Logic(width: 8),
        infiniteCredits: Logic(),
        counterWidth: 8,
        initialConsumed: 0xfc,
        initialAdvertisedLimit: 0xff,
        initiallyInitialized: true);
    await tracker.build();

    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'consumeCount': 0,
        'updateValid': 0,
        'advertisedLimitUpdate': 0,
        'infiniteCredits': 0,
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'consumeCount': 0,
        'updateValid': 0,
        'advertisedLimitUpdate': 0,
        'infiniteCredits': 0,
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'consumeCount': 3,
        'updateValid': 0,
        'advertisedLimitUpdate': 0,
        'infiniteCredits': 0,
      }, {
        'consumed': 0xfc,
        'availableCredits': 3,
        'canConsume': 1,
        'acceptedConsumeCount': 3,
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'consumeCount': 3,
        'updateValid': 0,
        'advertisedLimitUpdate': 0,
        'infiniteCredits': 0,
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'consumeCount': 2,
        'updateValid': 1,
        'advertisedLimitUpdate': 1,
        'infiniteCredits': 0,
      }, {
        'consumed': 0xff,
        'availableCredits': 2,
        'canConsume': 1,
        'updateOutOfWindow': 0,
        'staleUpdate': 0,
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'consumeCount': 2,
        'updateValid': 1,
        'advertisedLimitUpdate': 1,
        'infiniteCredits': 0,
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'consumeCount': 1,
        'updateValid': 0,
        'advertisedLimitUpdate': 0,
        'infiniteCredits': 0,
      }, {
        'consumed': 1,
        'availableCredits': 0,
        'canConsume': 0,
        'underflow': 1,
      }),
    ];

    await SimCompare.checkFunctionalVector(tracker, vectors);
    checkIverilogVector(tracker, vectors);
  });

  test('rejects stale and ambiguous finite updates, supports infinite mode',
      () async {
    final tracker = ModuloCreditTracker(
        clk: Logic(),
        reset: Logic(),
        consumeCount: Logic(width: 4),
        updateValid: Logic(),
        advertisedLimit: Logic(width: 8),
        infiniteCredits: Logic(),
        counterWidth: 8,
        initialConsumed: 0x10,
        initialAdvertisedLimit: 0x20,
        initiallyInitialized: true);
    await tracker.build();

    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'consumeCount': 0,
        'updateValid': 0,
        'advertisedLimitUpdate': 0,
        'infiniteCredits': 0,
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'consumeCount': 0,
        'updateValid': 0,
        'advertisedLimitUpdate': 0,
        'infiniteCredits': 0,
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'consumeCount': 0,
        'updateValid': 1,
        'advertisedLimitUpdate': 0x1f,
        'infiniteCredits': 0,
      }, {
        'staleUpdate': 1,
        'advertisedLimit': 0x20
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'consumeCount': 0,
        'updateValid': 1,
        'advertisedLimitUpdate': 0x1f,
        'infiniteCredits': 0,
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'consumeCount': 0,
        'updateValid': 1,
        'advertisedLimitUpdate': 0x90,
        'infiniteCredits': 0,
      }, {
        'updateOutOfWindow': 1,
        'advertisedLimit': 0x20
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'consumeCount': 0,
        'updateValid': 1,
        'advertisedLimitUpdate': 0x90,
        'infiniteCredits': 0,
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'consumeCount': 15,
        'updateValid': 1,
        'advertisedLimitUpdate': 0,
        'infiniteCredits': 1,
      }, {
        'canConsume': 1,
        'availableCredits': 0xff
      }),
    ];

    await SimCompare.checkFunctionalVector(tracker, vectors);
    checkIverilogVector(tracker, vectors);
  });

  test('does not accept consumption or updates while clearing', () async {
    final tracker = ModuloCreditTracker(
        clk: Logic(),
        reset: Logic(),
        clear: Logic(),
        consumeCount: Logic(width: 4),
        updateValid: Logic(),
        advertisedLimit: Logic(width: 8),
        infiniteCredits: Logic(),
        counterWidth: 8,
        initialConsumed: 0x10,
        initialAdvertisedLimit: 0x20,
        initiallyInitialized: true);
    await tracker.build();

    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'clear': 0,
        'consumeCount': 0,
        'updateValid': 0,
        'advertisedLimitUpdate': 0,
        'infiniteCredits': 0,
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'clear': 0,
        'consumeCount': 0,
        'updateValid': 0,
        'advertisedLimitUpdate': 0,
        'infiniteCredits': 0,
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'clear': 1,
        'consumeCount': 4,
        'updateValid': 1,
        'advertisedLimitUpdate': 0x30,
        'infiniteCredits': 0,
      }, {
        'canConsume': 0,
        'acceptedConsumeCount': 0,
        'underflow': 0,
        'updateOutOfWindow': 0,
        'staleUpdate': 0,
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'clear': 1,
        'consumeCount': 4,
        'updateValid': 1,
        'advertisedLimitUpdate': 0x30,
        'infiniteCredits': 0,
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'clear': 0,
        'consumeCount': 0,
        'updateValid': 0,
        'advertisedLimitUpdate': 0,
        'infiniteCredits': 0,
      }, {
        'consumed': 0x10,
        'advertisedLimit': 0x20,
      }),
    ];

    await SimCompare.checkFunctionalVector(tracker, vectors);
    checkIverilogVector(tracker, vectors);
  });
}
