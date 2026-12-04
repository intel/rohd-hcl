// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_berlekamp_massey_test.dart
// Tests for Bch Berlekamp Massey.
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
  tearDown(Simulator.reset);

  for (final capacity in [1, 2]) {
    test('accepts surplus syndromes for correction capacity $capacity',
        () async {
      final code = BchCode(
        field: BinaryExtensionField(
          modulus: BinaryPolynomial.fromBinary('10011'),
        ),
        designedDistance: 2 * capacity + 3,
      );
      var received = code.encode(BigInt.one) ^ (BigInt.one << 3);
      if (capacity == 2) {
        received ^= BigInt.one << 7;
      }
      final syndromes = code.syndromes(received);
      var packedSyndromes = BigInt.zero;
      for (var index = 0; index < syndromes.length; index++) {
        packedSyndromes |=
            syndromes[index].value << (index * code.field.degree);
      }
      final reference = code.errorLocator(
        received,
        correctionCapacity: capacity,
      );
      var expected = BigInt.zero;
      for (var index = 0; index < reference.coefficients.length; index++) {
        expected |=
            reference.coefficients[index].value << (index * code.field.degree);
      }
      final dut = BchBerlekampMassey(
        Logic(width: syndromes.length * code.field.degree),
        code: code,
        correctionCapacity: capacity,
      );
      await dut.build();
      await SimCompare.checkFunctionalVector(dut, [
        Vector({
          'syndromes': packedSyndromes
        }, {
          'locator': expected,
          'locatorDegree': capacity,
          'valid': 1,
        }),
      ]);
    });
  }

  test('generates a configurable two-error locator', () async {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );
    final received =
        code.encode(BigInt.from(0x53)) ^ (BigInt.one << 3) ^ (BigInt.one << 7);
    final values = code.syndromes(received).take(4).toList();
    var packedSyndromes = BigInt.zero;
    for (var index = 0; index < values.length; index++) {
      packedSyndromes |= values[index].value << (index * code.field.degree);
    }
    final alpha3 = code.field.x.pow(BigInt.from(3));
    final alpha7 = code.field.x.pow(BigInt.from(7));
    final coefficients = [code.field.one, alpha3 + alpha7, alpha3 * alpha7];
    var expected = BigInt.zero;
    for (var index = 0; index < coefficients.length; index++) {
      expected |= coefficients[index].value << (index * code.field.degree);
    }

    final dut = BchBerlekampMassey(
      Logic(width: code.field.degree * 4),
      code: code,
      correctionCapacity: 2,
    );
    await dut.build();
    await SimCompare.checkFunctionalVector(
      dut,
      [
        Vector(
          {'syndromes': packedSyndromes},
          {'locator': expected, 'locatorDegree': 2, 'valid': 1},
        ),
      ],
    );
  });
}
