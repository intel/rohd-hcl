// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_correction_test.dart
// Tests for Reed Solomon Correction.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('replays Forney magnitudes and extracts the message', () async {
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
    final encoded = code.encode(message);
    final received = [...encoded];
    final positions = [1, 4];
    final magnitudes = [field.elementFromInt(3), field.elementFromInt(5)];
    for (var index = 0; index < positions.length; index++) {
      received[positions[index]] += magnitudes[index];
    }
    final expectedCorrected = code.correct(received, positions, magnitudes);
    var packedReceived = BigInt.zero;
    var packedMagnitudes = BigInt.zero;
    for (var index = 0; index < code.length; index++) {
      packedReceived |= received[index].value << (index * field.degree);
      packedMagnitudes |= (index == positions[0]
              ? magnitudes[0].value
              : index == positions[1]
                  ? magnitudes[1].value
                  : BigInt.zero) <<
          (index * field.degree);
    }
    var packedExpected = BigInt.zero;
    for (var index = 0; index < expectedCorrected.length; index++) {
      packedExpected |=
          expectedCorrected[index].value << (index * field.degree);
    }
    final dut = ReedSolomonCorrection(
      Logic(width: code.length * field.degree),
      Logic(width: code.length * field.degree),
      Logic(width: code.length),
      code: code,
    );
    await dut.build();
    await SimCompare.checkFunctionalVector(
      dut,
      [
        Vector(
          {
            'received': packedReceived,
            'magnitudes': packedMagnitudes,
            'errorMask': (BigInt.one << 1) | (BigInt.one << 4),
          },
          {
            'corrected': packedExpected,
            'message': message[0].value |
                (message[1].value << field.degree) |
                (message[2].value << (2 * field.degree)),
            'valid': 1,
          },
        ),
      ],
    );
  });
}
