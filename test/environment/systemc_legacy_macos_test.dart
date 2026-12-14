// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// systemc_legacy_macos_test.dart
// Tests the temporary macOS SystemC vector compatibility runner.
//
// 2026 December 8
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart' show Vector;
import 'package:test/test.dart';

import 'systemc_legacy_macos.dart';
import 'systemc_test_utils.dart';

class _WidePassthrough extends Module {
  _WidePassthrough() {
    final data = addInput('data', Logic(width: 80), width: 80);
    addOutput('out', width: 80) <= data;
  }
}

class _Register extends Module {
  _Register() {
    final clk = addInput('clk', Logic());
    final data = addInput('data', Logic(width: 8), width: 8);
    addOutput('out', width: 8) <= flop(clk, data);
  }
}

void main() {
  test('comparison uses the available macOS SystemC installation', () async {
    if (!Platform.isMacOS || !canRunSystemC()) {
      return;
    }
    final dut = _WidePassthrough();
    await dut.build();
    final vectors = [
      Vector({'data': 7}, {'out': 7})
    ];
    expect(checkSystemCVector(dut, vectors, requireTool: true), isTrue);
    final include = systemCHeaderArguments
        .where((argument) => argument.startsWith('-I'))
        .firstOrNull;
    final library = systemCHeaderArguments
        .where((argument) => argument.startsWith('-L'))
        .firstOrNull;
    if (include != null && library != null) {
      expect(
          checkSystemCVector(dut, vectors,
              systemcHome: include.substring(2),
              systemcLib: library.substring(2),
              requireTool: true),
          isTrue);
    }
  });

  test('wide vectors retain omitted inputs and report mismatches', () async {
    if (!canRunSystemC()) {
      return;
    }
    final dut = _WidePassthrough();
    await dut.build();
    final wide = (BigInt.one << 79) + BigInt.from(42);
    expect(
        checkLegacyMacOSSystemCVector(
            dut,
            [
              Vector({'data': wide}, {}),
              Vector({}, {'out': wide}),
            ],
            systemCHeaderArguments),
        isTrue);
    expect(
        () => checkLegacyMacOSSystemCVector(
            dut,
            [
              Vector({'data': wide}, {'out': BigInt.one})
            ],
            systemCHeaderArguments),
        throwsA(isA<TestFailure>().having((error) => error.toString(),
            'diagnostic', contains('vector 0 out'))));
    expect(
        () => checkLegacyMacOSSystemCVector(
            dut,
            [
              Vector({'data': LogicValue.x}, {})
            ],
            systemCHeaderArguments),
        throwsArgumentError);
  });

  test('explicit and automatic clocks follow vector timing', () async {
    if (!canRunSystemC()) {
      return;
    }
    final dut = _Register();
    await dut.build();
    expect(
        checkLegacyMacOSSystemCVector(
            dut,
            [
              Vector({'clk': 0, 'data': 2}, {}),
              Vector({'clk': 1}, {'out': 2}),
              Vector({'clk': 0, 'data': 3}, {'out': 2}),
              Vector({'clk': 1}, {'out': 3}),
            ],
            systemCHeaderArguments),
        isTrue);
    expect(
        checkLegacyMacOSSystemCVector(
            dut,
            [
              Vector({'data': 1}, {'out': 0}),
              Vector({'data': 2}, {'out': 1}),
            ],
            systemCHeaderArguments),
        isTrue);
  });
}
