// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_chien_search_test.dart
// Tests for Bch Chien Search.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('locates two BCH error positions from a locator polynomial', () async {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );
    const capacity = 2;
    final firstRoot = code.field.x.pow(BigInt.from(3));
    final secondRoot = code.field.x.pow(BigInt.from(7));
    final coefficients = [
      code.field.one,
      firstRoot + secondRoot,
      firstRoot * secondRoot,
    ];
    var locator = BigInt.zero;
    for (var index = 0; index < coefficients.length; index++) {
      locator |= coefficients[index].value << (index * code.field.degree);
    }

    final dut = BchChienSearch(
      Logic(width: code.field.degree * (capacity + 1)),
      Logic(width: (capacity + 1).bitLength),
      code: code,
      correctionCapacity: capacity,
    );
    await dut.build();
    final vectors = [
      Vector(
        {'locator': locator, 'locatorDegree': 2},
        {
          'errorMask': (BigInt.one << 3) | (BigInt.one << 7),
          'errorCount': 2,
          'valid': 1,
          'uncorrectable': 0,
        },
      ),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
  });
}
