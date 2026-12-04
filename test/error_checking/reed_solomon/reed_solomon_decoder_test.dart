// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_decoder_test.dart
// Tests for Reed Solomon Decoder.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('decodes two compact Reed-Solomon symbol errors', () async {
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
    final cleanReceived = [...received];
    received[1] += field.elementFromInt(3);
    received[4] += field.elementFromInt(5);
    var packedReceived = BigInt.zero;
    for (var index = 0; index < received.length; index++) {
      packedReceived |= received[index].value << (index * field.degree);
    }
    var packedCleanReceived = BigInt.zero;
    for (var index = 0; index < cleanReceived.length; index++) {
      packedCleanReceived |=
          cleanReceived[index].value << (index * field.degree);
    }
    final dut = ReedSolomonDecoder(
      Logic(width: code.length * field.degree),
      code: code,
      correctionCapacity: 2,
    );
    await dut.build();
    await SimCompare.checkFunctionalVector(
      dut,
      [
        Vector(
          {
            'received': packedCleanReceived,
          },
          {
            'message': message[0].value |
                (message[1].value << field.degree) |
                (message[2].value << (2 * field.degree)),
            'errorDetected': 0,
            'correctedValid': 1,
            'uncorrectable': 0,
          },
        ),
        Vector(
          {'received': packedReceived},
          {
            'message': message[0].value |
                (message[1].value << field.degree) |
                (message[2].value << (2 * field.degree)),
            'errorDetected': 1,
            'correctedValid': 1,
            'uncorrectable': 0,
          },
        ),
      ],
    );
  });
}
