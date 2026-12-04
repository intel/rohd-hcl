// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_single_error_decoder_test.dart
// Tests for Bch Single Error Decoder.
//
// 2026 September 6
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('matches software single-error decoder outcomes', () async {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );
    final input = Logic(width: code.length);
    final decoder = BchSingleErrorDecoder(input, code: code);
    await decoder.build();
    final encoded = code.encode(BigInt.from(0x53));
    final vectors = <Vector>[
      for (final received in [
        encoded,
        encoded ^ (BigInt.one << 3),
        encoded ^ (BigInt.one << 3) ^ (BigInt.one << 7),
      ])
        Vector(
          {'codeword': received},
          {
            'correctedCodeword': code.decodeSingleError(received).codeword,
            'message': code.decodeSingleError(received).message,
            'errorDetected':
                code.decodeSingleError(received).status.errorDetected ? 1 : 0,
            'corrected':
                code.decodeSingleError(received).status.corrected ? 1 : 0,
            'uncorrectable':
                code.decodeSingleError(received).status.uncorrectable ? 1 : 0,
          },
        ),
    ];
    await SimCompare.checkFunctionalVector(decoder, vectors);
  });
}
