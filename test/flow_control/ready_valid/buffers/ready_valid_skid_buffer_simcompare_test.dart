// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_skid_buffer_simcompare_test.dart
// Compares ready/valid skid-buffer behavior in functional and Icarus RTL simulation.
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

Future<void> _checkParity(Module module, List<Vector> vectors) async {
  await module.build();
  await SimCompare.checkFunctionalVector(module, vectors);
  checkIverilogVector(module, vectors);
}

ReadyValidInterface<Logic> _interface() =>
    ReadyValidInterface<Logic>(Logic(width: 8, name: 'data'));

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('skid buffer matches RTL for stalled capture and delayed release',
      () async {
    final buffer = ReadyValidSkidBuffer<Logic>(
        clk: Logic(),
        reset: Logic(),
        upstream: _interface(),
        downstream: _interface());
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'upstream_valid': 0,
        'upstream_data': 0,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'upstream_valid': 0,
        'upstream_data': 0,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'upstream_valid': 1,
        'upstream_data': 0x11,
        'downstream_ready': 0
      }, {
        'upstream_ready': 1,
        'downstream_valid': 1,
        'downstream_data': 0x11
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'upstream_valid': 1,
        'upstream_data': 0x11,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'upstream_valid': 1,
        'upstream_data': 0x22,
        'downstream_ready': 1
      }, {
        'upstream_ready': 0,
        'downstream_valid': 1,
        'downstream_data': 0x11
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'upstream_valid': 1,
        'upstream_data': 0x22,
        'downstream_ready': 1
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'upstream_valid': 1,
        'upstream_data': 0x22,
        'downstream_ready': 1
      }, {
        'upstream_ready': 1,
        'downstream_valid': 1,
        'downstream_data': 0x22
      }),
      Vector({
        'clk': 0,
        'reset': 0,
        'upstream_valid': LogicValue.x,
        'upstream_data': 0x33,
        'downstream_ready': 1
      }, {
        'upstream_ready': 1,
        'downstream_valid': LogicValue.x,
        'downstream_data': 0x33
      })
    ];

    await _checkParity(buffer, vectors);
  });
}
