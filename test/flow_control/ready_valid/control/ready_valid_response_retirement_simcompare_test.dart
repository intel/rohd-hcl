// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_response_retirement_simcompare_test.dart
// Compares buffered keyed response retirement in functional and Icarus RTL.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('buffered response retirement matches RTL ordering', () async {
    final retirement = ReadyValidBufferedResponseRetirement<Logic>(
        clk: Logic(),
        reset: Logic(),
        requestValid: Logic(),
        requestKey: Logic(width: 2),
        upstream: ReadyValidInterface<Logic>(Logic(name: 'response', width: 2),
            contract: ReadyValidContract.validThenReady),
        downstream: ReadyValidInterface<Logic>(
            Logic(name: 'response', width: 2),
            contract: ReadyValidContract.readyAndValid),
        keyCount: 4,
        requestDepth: 2,
        responseDepthPerKey: 1,
        responseKey: (response) => response);
    await retirement.build();

    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'requestValid': 0,
        'requestKey': 0,
        'upstream_valid': 0,
        'upstream_response': 0,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'requestValid': 0,
        'requestKey': 0,
        'upstream_valid': 0,
        'upstream_response': 0,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'requestValid': 1,
        'requestKey': 1,
        'upstream_valid': 0,
        'upstream_response': 0,
        'downstream_ready': 0
      }, {
        'requestReady': 1,
        'downstream_valid': 0
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'requestValid': 1,
        'requestKey': 1,
        'upstream_valid': 0,
        'upstream_response': 0,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'requestValid': 1,
        'requestKey': 2,
        'upstream_valid': 0,
        'upstream_response': 0,
        'downstream_ready': 0
      }, {
        'requestReady': 1
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'requestValid': 1,
        'requestKey': 2,
        'upstream_valid': 0,
        'upstream_response': 0,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'requestValid': 0,
        'requestKey': 0,
        'upstream_valid': 1,
        'upstream_response': 2,
        'downstream_ready': 0
      }, {
        'upstream_ready': 1,
        'downstream_valid': 0
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'requestValid': 0,
        'requestKey': 0,
        'upstream_valid': 1,
        'upstream_response': 2,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'requestValid': 0,
        'requestKey': 0,
        'upstream_valid': 1,
        'upstream_response': 1,
        'downstream_ready': 1
      }, {
        'upstream_ready': 1,
        'downstream_valid': 0
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'requestValid': 0,
        'requestKey': 0,
        'upstream_valid': 1,
        'upstream_response': 1,
        'downstream_ready': 1
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'requestValid': 0,
        'requestKey': 0,
        'upstream_valid': 0,
        'upstream_response': 0,
        'downstream_ready': 1
      }, {
        'downstream_valid': 1,
        'downstream_response': 1
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'requestValid': 0,
        'requestKey': 0,
        'upstream_valid': 0,
        'upstream_response': 0,
        'downstream_ready': 1
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'requestValid': 0,
        'requestKey': 0,
        'upstream_valid': 0,
        'upstream_response': 0,
        'downstream_ready': 1
      }, {
        'downstream_valid': 1,
        'downstream_response': 2,
        'empty': 0
      }),
    ];

    await SimCompare.checkFunctionalVector(retirement, vectors);
    SimCompare.checkIverilogVector(retirement, vectors);
  });
}
