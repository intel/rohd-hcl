// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_fragmenter_simcompare_test.dart
// Compares fragment sequencing in functional and Icarus RTL simulation.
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

  test('fragmenter matches RTL through capture and a stalled final beat',
      () async {
    final fragmenter = ReadyValidFragmenter<Logic, Logic>(
        clk: Logic(),
        reset: Logic(),
        upstream: ReadyValidInterface<Logic>(Logic(name: 'request', width: 8),
            contract: ReadyValidContract.validThenReady),
        downstream: ReadyValidInterface<Frame<Logic>>(
            Frame(Logic(name: 'fragment', width: 8)),
            contract: ReadyValidContract.readyAndValid),
        fragmentCount: Logic(width: 2),
        maximumFragments: 3,
        generatorName: 'test0',
        fragmentGenerator: (request, index) =>
            (request + index.zeroExtend(request.width))
                .getRange(0, request.width));
    await fragmenter.build();

    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'fragmentCount': 1,
        'upstream_valid': 0,
        'upstream_request': 0,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'fragmentCount': 1,
        'upstream_valid': 0,
        'upstream_request': 0,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'fragmentCount': 1,
        'upstream_valid': 1,
        'upstream_request': 0x40,
        'downstream_ready': 0
      }, {
        'invalidFragmentCount': 0,
        'upstream_ready': 1,
        'downstream_valid': 0,
        'downstream_fragment_frame': 0
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'fragmentCount': 1,
        'upstream_valid': 1,
        'upstream_request': 0x40,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'fragmentCount': 1,
        'upstream_valid': 0,
        'upstream_request': 0,
        'downstream_ready': 0
      }, {
        'invalidFragmentCount': 0,
        'upstream_ready': 0,
        'downstream_valid': 1,
        'downstream_fragment_frame': 0x140
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'fragmentCount': 1,
        'upstream_valid': 0,
        'upstream_request': 0,
        'downstream_ready': 1
      }, {}),
    ];

    await SimCompare.checkFunctionalVector(fragmenter, vectors);
    checkIverilogVector(fragmenter, vectors);
  });
}
