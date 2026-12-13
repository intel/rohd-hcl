// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_berlekamp_massey_capacity3_test.dart
// Tests for Bch Berlekamp Massey Capacity3.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/src/arithmetic/finite_field/binary_extension_field.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_polynomial.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_berlekamp_massey.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_code.dart';
import 'package:test/test.dart';

void main() {
  test('validates capacity-three locator with one short vector', () async {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('1011'),
      ),
      designedDistance: 7,
    );
    final received = BigInt.from(1) ^
        (BigInt.one << 1) ^
        (BigInt.one << 2) ^
        (BigInt.one << 4);
    final oracle = code.errorLocator(
      received,
      correctionCapacity: 3,
    );
    var packedExpected = BigInt.zero;
    for (var index = 0; index < oracle.coefficients.length; index++) {
      packedExpected |=
          oracle.coefficients[index].value << (index * code.field.degree);
    }
    final syndromes = code.syndromes(received).take(6).toList();
    var packedSyndromes = BigInt.zero;
    for (var index = 0; index < syndromes.length; index++) {
      packedSyndromes |= syndromes[index].value << (index * code.field.degree);
    }

    final dut = BchBerlekampMassey(
      Logic(width: code.field.degree * 6),
      code: code,
      correctionCapacity: 3,
    );
    await dut.build();
    await SimCompare.checkFunctionalVector(
      dut,
      [
        Vector(
          {'syndromes': packedSyndromes},
          {
            'locator': packedExpected,
            'locatorDegree': oracle.degree,
            'valid': oracle.valid ? 1 : 0,
          },
        ),
      ],
    );
  });
}
