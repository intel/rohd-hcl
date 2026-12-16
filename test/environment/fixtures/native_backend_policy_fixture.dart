// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// native_backend_policy_fixture.dart
// Fixture for isolated native backend policy tests.
//
// 2026 December 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:test/test.dart';

import '../systemc_test_utils.dart';
import '../verilator_test_utils.dart';

class _Probe extends Module {
  _Probe() {
    final input = addInput('value', Logic());
    addOutput('out') <= input;
  }
}

void main(List<String> arguments) {
  final scenarios = <String, FutureOr<void> Function()>{
    'Verilator comparison': () async {
      final dut = _Probe();
      await dut.build();
      checkVerilatorVector(dut, [
        Vector({'value': 0}, {'out': 0})
      ]);
      checkVerilatorVector(dut, [
        Vector({'value': 0}, {'out': 0})
      ]);
      File(Platform.environment['NATIVE_POLICY_MARKER']!)
          .writeAsStringSync('ok');
      expect(Platform.environment['NATIVE_POLICY_FAIL'], isNot('1'));
    },
    'Verilator lint': () async {
      final dut = _Probe();
      await dut.build();
      expectNoVerilatorWarnings(dut, ['LATCH']);
      expectNoVerilatorWarnings(dut, ['LATCH']);
      File(Platform.environment['NATIVE_POLICY_MARKER']!)
          .writeAsStringSync('ok');
      expect(Platform.environment['NATIVE_POLICY_FAIL'], isNot('1'));
    },
    'SystemC harness': () {
      expect(canRunSystemC(), isFalse);
      expect(canRunSystemC(), isFalse);
      File(Platform.environment['NATIVE_POLICY_MARKER']!)
          .writeAsStringSync('ok');
      expect(Platform.environment['NATIVE_POLICY_FAIL'], isNot('1'));
    },
    'SystemC comparison': () async {
      final dut = _Probe();
      await dut.build();
      checkSystemCVector(
          dut,
          [
            Vector({'value': 0}, {'out': 0})
          ],
          systemcHome: '/nonexistent/rohd-hcl-systemc',
          systemcLib: '/nonexistent/rohd-hcl-systemc');
      checkSystemCVector(
          dut,
          [
            Vector({'value': 0}, {'out': 0})
          ],
          systemcHome: '/nonexistent/rohd-hcl-systemc',
          systemcLib: '/nonexistent/rohd-hcl-systemc');
      File(Platform.environment['NATIVE_POLICY_MARKER']!)
          .writeAsStringSync('ok');
      expect(Platform.environment['NATIVE_POLICY_FAIL'], isNot('1'));
    },
  };
  if (arguments.length > 1 ||
      (arguments.isNotEmpty && !scenarios.containsKey(arguments.single))) {
    throw ArgumentError.value(
        arguments, 'arguments', 'Unknown policy scenario');
  }
  for (final scenario in scenarios.entries) {
    if (arguments.isEmpty || arguments.single == scenario.key) {
      test(scenario.key, scenario.value);
    }
  }
}
