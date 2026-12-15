// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_identity_simcompare_test.dart
// Compares ready/valid identity behavior with generated RTL.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart' show checkIverilogVector;
import 'package:test/test.dart';

import 'ready_valid_identity_fixture.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('identity handshake matches functional and generated RTL', () async {
    final fixture = ReadyValidIdentityFixture(
        clk: Logic(),
        reset: Logic(),
        upstreamValid: Logic(),
        upstreamData: Logic(width: 8),
        downstreamReady: Logic());
    await fixture.build();

    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'upstreamValid': 0,
        'upstreamData': 0,
        'downstreamReady': 1
      }, {
        'upstreamReady': 1,
        'downstreamValid': 0,
        'downstreamData': 0
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'upstreamValid': 1,
        'upstreamData': 0x5a,
        'downstreamReady': 0
      }, {
        'upstreamReady': 0,
        'downstreamValid': 1,
        'downstreamData': 0x5a
      }),
      Vector({
        'clk': 0,
        'reset': 0,
        'upstreamValid': 1,
        'upstreamData': 0x5a,
        'downstreamReady': 0
      }, {
        'upstreamReady': 0,
        'downstreamValid': 1,
        'downstreamData': 0x5a
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'upstreamValid': 1,
        'upstreamData': 0x5a,
        'downstreamReady': 1
      }, {
        'upstreamReady': 1,
        'downstreamValid': 1,
        'downstreamData': 0x5a
      }),
      Vector({
        'clk': 0,
        'reset': 0,
        'upstreamValid': 0,
        'upstreamData': 0,
        'downstreamReady': 1
      }, {
        'upstreamReady': 1,
        'downstreamValid': 0,
        'downstreamData': 0
      })
    ];

    await SimCompare.checkFunctionalVector(fixture, vectors);
    checkIverilogVector(fixture, vectors);
  });
}
