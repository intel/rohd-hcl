// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_register_slice_simcompare_test.dart
// Compares the two-entry register slice with generated RTL.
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

  test('register slice matches RTL through fill, stall, drain, and flush',
      () async {
    final slice = ReadyValidRegisterSlice<Logic>(
      clk: Logic(),
      reset: Logic(),
      upstream: ReadyValidInterface<Logic>(
          Logic(width: 8, name: 'registerSliceData')),
      downstream: ReadyValidInterface<Logic>(
          Logic(width: 8, name: 'registerSliceData')),
      flush: Logic(),
    );
    await slice.build();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'flush': 0,
        'upstream_valid': 0,
        'upstream_registerSliceData': 0,
        'downstream_ready': 0,
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'flush': 0,
        'upstream_valid': 0,
        'upstream_registerSliceData': 0,
        'downstream_ready': 0,
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'flush': 0,
        'upstream_valid': 1,
        'upstream_registerSliceData': 0x11,
        'downstream_ready': 0,
      }, {
        'upstream_ready': 1,
        'downstream_valid': 0,
        'occupancy': 0,
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'flush': 0,
        'upstream_valid': 1,
        'upstream_registerSliceData': 0x11,
        'downstream_ready': 0,
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'flush': 0,
        'upstream_valid': 1,
        'upstream_registerSliceData': 0x22,
        'downstream_ready': 0,
      }, {
        'upstream_ready': 1,
        'downstream_valid': 1,
        'downstream_registerSliceData': 0x11,
        'occupancy': 1,
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'flush': 0,
        'upstream_valid': 1,
        'upstream_registerSliceData': 0x22,
        'downstream_ready': 0,
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'flush': 0,
        'upstream_valid': 0,
        'upstream_registerSliceData': 0,
        'downstream_ready': 1,
      }, {
        'upstream_ready': 0,
        'downstream_valid': 1,
        'downstream_registerSliceData': 0x11,
        'occupancy': 2,
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'flush': 0,
        'upstream_valid': 0,
        'upstream_registerSliceData': 0,
        'downstream_ready': 1,
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'flush': 0,
        'upstream_valid': 0,
        'upstream_registerSliceData': 0,
        'downstream_ready': 1,
      }, {
        'upstream_ready': 1,
        'downstream_valid': 1,
        'downstream_registerSliceData': 0x22,
        'occupancy': 1,
      }),
      Vector({
        'clk': 0,
        'reset': 0,
        'flush': 1,
        'upstream_valid': 1,
        'upstream_registerSliceData': 0x33,
        'downstream_ready': 0,
      }, {
        'upstream_ready': 0,
        'downstream_valid': 1,
        'downstream_registerSliceData': 0x22,
        'occupancy': 1,
      }),
      Vector({
        'downstream_ready': 1
      }, {
        'upstream_ready': 0,
        'downstream_valid': 1,
        'downstream_registerSliceData': 0x22,
      }),
      Vector({
        'clk': 1
      }, {
        'upstream_ready': 0,
        'downstream_valid': 0,
        'occupancy': 0,
      }),
      Vector({
        'clk': 0,
        'flush': 0,
      }, {
        'upstream_ready': 1,
        'downstream_valid': 0,
        'occupancy': 0,
      }),
      Vector({
        'clk': 1
      }, {
        'downstream_valid': 1,
        'downstream_registerSliceData': 0x33,
        'occupancy': 1,
      }),
    ];

    await SimCompare.checkFunctionalVector(slice, vectors);
    checkIverilogVector(slice, vectors);
  });
}
