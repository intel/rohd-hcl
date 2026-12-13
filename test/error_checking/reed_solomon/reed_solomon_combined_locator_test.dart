// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_combined_locator_test.dart
// Tests for Reed Solomon Combined Locator.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('multiplies erasure and unknown-error locators', () async {
    final field = BinaryExtensionField(
      modulus: BinaryPolynomial.fromBinary('1011'),
    );
    final code = ReedSolomonCode(
      field: field,
      length: 7,
      messageSymbols: 3,
    );
    final erasure = code.erasureLocator([1]);
    final error = [
      field.one,
      field.x.pow(BigInt.from(4)),
    ];
    final expectedCoefficients = [
      for (var index = 0; index < erasure.length + error.length - 1; index++)
        field.zero,
    ];
    for (var erasureIndex = 0; erasureIndex < erasure.length; erasureIndex++) {
      for (var errorIndex = 0; errorIndex < error.length; errorIndex++) {
        expectedCoefficients[erasureIndex + errorIndex] +=
            erasure[erasureIndex] * error[errorIndex];
      }
    }
    var expected = BigInt.zero;
    for (var index = 0; index < expectedCoefficients.length; index++) {
      expected |= expectedCoefficients[index].value << (index * field.degree);
    }

    final erasureInput = Logic(width: 2 * field.degree);
    final errorInput = Logic(width: 2 * field.degree);
    final dut = ReedSolomonCombinedLocator(
      erasureInput,
      errorInput,
      code: code,
      erasureCount: 1,
      errorCapacity: 1,
    );
    await dut.build();

    var packedErasure = BigInt.zero;
    for (var index = 0; index < erasure.length; index++) {
      packedErasure |= erasure[index].value << (index * field.degree);
    }
    var packedError = BigInt.zero;
    for (var index = 0; index < error.length; index++) {
      packedError |= error[index].value << (index * field.degree);
    }
    await SimCompare.checkFunctionalVector(
      dut,
      [
        Vector(
          {'erasureLocator': packedErasure, 'errorLocator': packedError},
          {'locator': expected},
        ),
      ],
    );
  });
}
