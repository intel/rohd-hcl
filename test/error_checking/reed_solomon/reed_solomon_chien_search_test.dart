// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_chien_search_test.dart
// Tests for Reed Solomon Chien Search.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('locates two Reed-Solomon error symbols', () async {
    final field = BinaryExtensionField(
      modulus: BinaryPolynomial.fromBinary('1011'),
    );
    final code = ReedSolomonCode(
      field: field,
      length: 7,
      messageSymbols: 3,
    );
    final positions = [1, 4];
    final coefficients = [
      field.one,
      field.x.pow(BigInt.from(positions[0])) +
          field.x.pow(BigInt.from(positions[1])),
      field.x.pow(BigInt.from(positions[0])) *
          field.x.pow(BigInt.from(positions[1])),
    ];
    var locator = BigInt.zero;
    for (var index = 0; index < coefficients.length; index++) {
      locator |= coefficients[index].value << (index * field.degree);
    }
    final dut = ReedSolomonChienSearch(
      Logic(width: field.degree * 3),
      Logic(width: 2.bitLength),
      code: code,
      correctionCapacity: 2,
    );
    await dut.build();
    await SimCompare.checkFunctionalVector(
      dut,
      [
        Vector(
          {'locator': locator, 'locatorDegree': 2},
          {
            'errorMask': (BigInt.one << 1) | (BigInt.one << 4),
            'errorCount': 2,
            'valid': 1,
            'uncorrectable': 0,
          },
        ),
        Vector(
          {'locator': locator, 'locatorDegree': 1},
          {
            'errorMask': (BigInt.one << 1) | (BigInt.one << 4),
            'errorCount': 2,
            'valid': 0,
            'uncorrectable': 1,
          },
        ),
        Vector(
          {'locator': 0, 'locatorDegree': 0},
          {'errorMask': 0x7f, 'errorCount': 3, 'valid': 0, 'uncorrectable': 1},
        ),
      ],
    );
  });
}
