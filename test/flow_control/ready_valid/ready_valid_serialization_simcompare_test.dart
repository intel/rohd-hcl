// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_serialization_simcompare_test.dart
// Checks generated RTL parity for ready/valid serialization storage behavior.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../environment/icarus_test_utils.dart';

TypedLogicArray<Logic, LogicValue> _array(String name) =>
    TypedLogicArray<Logic, LogicValue>(
        [1], ({name}) => Logic(name: name, width: 8),
        name: name);

Future<void> _checkParity(Module module, List<Vector> vectors) async {
  await module.build();
  await SimCompare.checkFunctionalVector(module, vectors);
  checkIverilogVector(module, vectors);
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('serializer matches RTL while its output is stalled', () async {
    final serializer = ReadyValidSerializer<Logic>(
        clk: Logic(),
        reset: Logic(),
        upstream: ReadyValidInterface<TypedLogicArray<Logic, LogicValue>>(
            _array('data')),
        downstream: ReadyValidInterface<Logic>(Logic(name: 'data', width: 8)));
    await _checkParity(serializer, [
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
        'downstream_valid': 0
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
        'downstream_ready': 0
      }, {
        'upstream_ready': 0,
        'downstream_valid': 1,
        'downstream_data': 0x11
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'upstream_valid': 0,
        'upstream_data': 0,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'upstream_valid': 0,
        'upstream_data': 0,
        'downstream_ready': 1
      }, {
        'upstream_ready': 1,
        'downstream_valid': 1,
        'downstream_data': 0x11
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'upstream_valid': 0,
        'upstream_data': 0,
        'downstream_ready': 1
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'upstream_valid': 1,
        'upstream_data': 0x22,
        'downstream_ready': 0
      }, {
        'upstream_ready': 1,
        'downstream_valid': 0
      })
    ]);
  });

  test('deserializer matches RTL while its completed output is stalled',
      () async {
    final deserializer = ReadyValidDeserializer<Logic>(
        clk: Logic(),
        reset: Logic(),
        upstream: ReadyValidInterface<Logic>(Logic(name: 'data', width: 8)),
        downstream: ReadyValidInterface<TypedLogicArray<Logic, LogicValue>>(
            _array('data')),
        length: 1);
    await _checkParity(deserializer, [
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
        'upstream_data': 0x22,
        'downstream_ready': 0
      }, {
        'upstream_ready': 1,
        'downstream_valid': 0
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'upstream_valid': 1,
        'upstream_data': 0x22,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'upstream_valid': 0,
        'upstream_data': 0,
        'downstream_ready': 0
      }, {
        'upstream_ready': 0,
        'downstream_valid': 1,
        'downstream_data': 0x22
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'upstream_valid': 0,
        'upstream_data': 0,
        'downstream_ready': 0
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'upstream_valid': 0,
        'upstream_data': 0,
        'downstream_ready': 1
      }, {
        'upstream_ready': 1,
        'downstream_valid': 1,
        'downstream_data': 0x22
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'upstream_valid': 0,
        'upstream_data': 0,
        'downstream_ready': 1
      }, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'upstream_valid': 0,
        'upstream_data': 0,
        'downstream_ready': 0
      }, {
        'upstream_ready': 1,
        'downstream_valid': 0
      })
    ]);
  });
}
