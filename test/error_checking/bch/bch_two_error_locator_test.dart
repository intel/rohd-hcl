// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_two_error_locator_test.dart
// Tests for Bch Two Error Locator.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('generates a two-error locator from four syndromes', () async {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );
    final received =
        code.encode(BigInt.from(0x53)) ^ (BigInt.one << 3) ^ (BigInt.one << 7);
    final syndromeValues = code.syndromes(received).take(4).toList();
    var packedSyndromes = BigInt.zero;
    for (var index = 0; index < syndromeValues.length; index++) {
      packedSyndromes |=
          syndromeValues[index].value << (index * code.field.degree);
    }

    final firstRoot = code.field.x.pow(BigInt.from(3));
    final secondRoot = code.field.x.pow(BigInt.from(7));
    final coefficients = [
      code.field.one,
      firstRoot + secondRoot,
      firstRoot * secondRoot,
    ];
    var expectedLocator = BigInt.zero;
    for (var index = 0; index < coefficients.length; index++) {
      expectedLocator |=
          coefficients[index].value << (index * code.field.degree);
    }

    final dut = BchTwoErrorLocator(
      Logic(width: code.field.degree * 4),
      code: code,
    );
    await dut.build();
    await SimCompare.checkFunctionalVector(
      dut,
      [
        Vector(
          {'syndromes': packedSyndromes},
          {'locator': expectedLocator, 'locatorDegree': 2, 'valid': 1},
        ),
      ],
    );
  });
}
