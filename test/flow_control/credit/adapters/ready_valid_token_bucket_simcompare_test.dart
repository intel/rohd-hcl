// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_token_bucket_simcompare_test.dart
// Compares token-bucket timing in functional and Icarus RTL simulation.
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

ReadyValidInterface<Logic> _interface() =>
    ReadyValidInterface<Logic>(Logic(name: 'data', width: 8),
        contract: ReadyValidContract.validThenReady);

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('token bucket matches RTL across stall, debit, and refill edges',
      () async {
    final bucket = ReadyValidTokenBucket<Logic>(
        clk: Logic(),
        reset: Logic(),
        upstream: _interface(),
        downstream: _interface(),
        cost: Logic(width: 2),
        capacity: 2,
        initialTokens: 1,
        refillAmount: 1,
        refillPeriod: 4);
    await bucket.build();

    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'cost': 0,
        'upstream_valid': 0,
        'upstream_data': 0,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'cost': 0,
        'upstream_valid': 0,
        'upstream_data': 0,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'cost': 1,
        'upstream_valid': 1,
        'upstream_data': 0x11,
        'downstream_ready': 0
      }, {
        'tokens': 1,
        'rateLimited': 0,
        'upstream_ready': 0,
        'downstream_valid': 1,
        'downstream_data': 0x11
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'cost': 1,
        'upstream_valid': 1,
        'upstream_data': 0x11,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'cost': 1,
        'upstream_valid': 1,
        'upstream_data': 0x11,
        'downstream_ready': 1
      }, {
        'tokens': 1,
        'rateLimited': 0,
        'upstream_ready': 1,
        'downstream_valid': 1,
        'downstream_data': 0x11
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'cost': 1,
        'upstream_valid': 1,
        'upstream_data': 0x11,
        'downstream_ready': 1
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'cost': 1,
        'upstream_valid': 1,
        'upstream_data': 0x22,
        'downstream_ready': 1
      }, {
        'tokens': 0,
        'rateLimited': 1,
        'upstream_ready': 0,
        'downstream_valid': 0,
        'downstream_data': 0x22
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'cost': 1,
        'upstream_valid': 1,
        'upstream_data': 0x22,
        'downstream_ready': 1
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'cost': 1,
        'upstream_valid': 1,
        'upstream_data': 0x22,
        'downstream_ready': 1
      }, {
        'tokens': 0,
        'rateLimited': 0,
        'upstream_ready': 1,
        'downstream_valid': 1,
        'downstream_data': 0x22
      }),
    ];

    await SimCompare.checkFunctionalVector(bucket, vectors);
    checkIverilogVector(bucket, vectors);
  });
}
