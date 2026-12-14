// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_reassembler_simcompare_test.dart
// Compares semantic reassembly timing in functional and Icarus RTL simulation.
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

  test('reassembler matches RTL through multibeat capture and stalled output',
      () async {
    final reassembler = ReadyValidReassembler<Logic, Logic>(
        clk: Logic(),
        reset: Logic(),
        upstream: ReadyValidInterface<Frame<Logic>>(
            Frame(Logic(name: 'fragment', width: 8)),
            contract: ReadyValidContract.validThenReady),
        downstream: ReadyValidInterface<Logic>(
            Logic(name: 'transaction', width: 16),
            contract: ReadyValidContract.readyAndValid),
        maximumFragments: 2,
        generatorName: 'test0',
        reassemblyGenerator: (fragments, count) =>
            fragments[0].zeroExtend(16) | (fragments[1].zeroExtend(16) << 8));
    await reassembler.build();

    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'upstream_valid': 0,
        'upstream_fragment_frame': 0,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'upstream_valid': 0,
        'upstream_fragment_frame': 0,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'upstream_valid': 1,
        'upstream_fragment_frame': 0x034,
        'downstream_ready': 0
      }, {
        'upstream_ready': 1,
        'downstream_valid': 0,
        'downstream_transaction': 0
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'upstream_valid': 1,
        'upstream_fragment_frame': 0x034,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'upstream_valid': 1,
        'upstream_fragment_frame': 0x112,
        'downstream_ready': 0
      }, {
        'upstream_ready': 1,
        'downstream_valid': 0
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'upstream_valid': 1,
        'upstream_fragment_frame': 0x112,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'upstream_valid': 0,
        'upstream_fragment_frame': 0,
        'downstream_ready': 0
      }, {
        'upstream_ready': 0,
        'downstream_valid': 1,
        'downstream_transaction': 0x1234,
        'fragmentCount': 2,
        'framingError': 0
      }),
    ];

    await SimCompare.checkFunctionalVector(reassembler, vectors);
    checkIverilogVector(reassembler, vectors);
  });
}
