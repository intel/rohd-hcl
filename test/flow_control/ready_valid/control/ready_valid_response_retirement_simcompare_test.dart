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

import '../../../environment/icarus_test_utils.dart';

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
    checkIverilogVector(retirement, vectors);
  });

  test('an early key-zero reply waits for a valid order token', () async {
    const requestDepth = 8;
    final retirement = ReadyValidBufferedResponseRetirement<Logic>(
      clk: Logic(),
      reset: Logic(),
      requestValid: Logic(),
      requestKey: Logic(width: 3),
      upstream: ValidThenReadyInterface(Logic(name: 'response', width: 3)),
      downstream:
          IrrevocableReadyValidInterface(Logic(name: 'response', width: 3)),
      keyCount: 8,
      requestDepth: requestDepth,
      responseDepthPerKey: 1,
      responseKey: (response) => response,
    );
    await retirement.build();

    final vectors = <Vector>[];
    void cycle(Map<String, int> inputs, [Map<String, int> outputs = const {}]) {
      vectors
        ..add(Vector({'clk': 0, ...inputs}, outputs))
        ..add(Vector({'clk': 1}, {}));
    }

    cycle({
      'reset': 1,
      'requestValid': 0,
      'requestKey': 0,
      'upstream_valid': 0,
      'upstream_response': 0,
      'downstream_ready': 0,
    });
    cycle(
        {'reset': 0, 'requestValid': 1, 'requestKey': 1}, {'requestReady': 1});
    cycle({'requestKey': 0}, {'requestReady': 1});
    cycle({'requestValid': 0, 'upstream_valid': 1},
        {'upstream_ready': 1, 'downstream_valid': 0});
    cycle(
        {'upstream_response': 1}, {'upstream_ready': 1, 'downstream_valid': 0});

    // Both replies can arrive before the token queue presents a valid head.
    for (var i = 0; i < requestDepth; i++) {
      cycle({'upstream_valid': 0});
    }
    const head = {'downstream_valid': 1, 'downstream_response': 1};
    cycle({}, head);
    cycle({'downstream_ready': 1}, head);
    cycle({}, {'downstream_valid': 1, 'downstream_response': 0});
    cycle({}, {'downstream_valid': 0, 'empty': 1});

    await SimCompare.checkFunctionalVector(retirement, vectors);
    SimCompare.checkIverilogVector(retirement, vectors);
  });
}
