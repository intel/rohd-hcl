// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_correction_stage_test.dart
// Tests for Bch Correction Stage.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('corrects a codeword using a Chien-generated error mask', () async {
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

    final encoded = code.encode(BigInt.from(0x53));
    final received = encoded ^ (BigInt.one << 3) ^ (BigInt.one << 7);
    final dut = BchCorrectionStage(
      Logic(width: code.length),
      Logic(width: code.field.degree * (capacity + 1)),
      Logic(width: (capacity + 1).bitLength),
      code: code,
      correctionCapacity: capacity,
    );
    await dut.build();

    await SimCompare.checkFunctionalVector(
      dut,
      [
        Vector(
          {
            'codeword': received,
            'locator': locator,
            'locatorDegree': 2,
          },
          {
            'correctedCodeword': encoded,
            'message': 0x53,
            'errorMask': (BigInt.one << 3) | (BigInt.one << 7),
            'valid': 1,
            'uncorrectable': 0,
            'errorCount': 2,
          },
        ),
      ],
    );
  });
}
