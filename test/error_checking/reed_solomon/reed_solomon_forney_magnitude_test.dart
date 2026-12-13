// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_forney_magnitude_test.dart
// Tests for Reed Solomon Forney Magnitude.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('evaluates magnitudes at Chien roots', () async {
    final field = BinaryExtensionField(
      modulus: BinaryPolynomial.fromBinary('1011'),
    );
    final code = ReedSolomonCode(
      field: field,
      length: 7,
      messageSymbols: 3,
    );
    final message = [
      field.elementFromInt(1),
      field.elementFromInt(2),
      field.elementFromInt(4),
    ];
    final received = [...code.encode(message)];
    final positions = [1, 4];
    final expectedMagnitudes = [
      field.elementFromInt(3),
      field.elementFromInt(5),
    ];
    for (var index = 0; index < positions.length; index++) {
      received[positions[index]] += expectedMagnitudes[index];
    }
    final locator = code.erasureLocator(positions);
    final syndromes = code.syndromes(received);
    var packedLocator = BigInt.zero;
    for (var index = 0; index < locator.length; index++) {
      packedLocator |= locator[index].value << (index * field.degree);
    }
    var packedSyndromes = BigInt.zero;
    for (var index = 0; index < syndromes.length; index++) {
      packedSyndromes |= syndromes[index].value << (index * field.degree);
    }
    var expected = BigInt.zero;
    for (var index = 0; index < positions.length; index++) {
      expected |=
          expectedMagnitudes[index].value << (positions[index] * field.degree);
    }
    final dut = ReedSolomonForneyMagnitude(
      Logic(width: field.degree * 3),
      Logic(width: field.degree * code.paritySymbols),
      Logic(width: code.length),
      code: code,
      correctionCapacity: 2,
    );
    await dut.build();
    await SimCompare.checkFunctionalVector(
      dut,
      [
        Vector(
          {
            'locator': packedLocator,
            'syndromes': packedSyndromes,
            'errorMask': (BigInt.one << 1) | (BigInt.one << 4),
          },
          {'magnitudes': expected, 'valid': 1},
        ),
      ],
    );
  });
}
