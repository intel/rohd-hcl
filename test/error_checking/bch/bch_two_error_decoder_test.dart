// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_two_error_decoder_test.dart
// Tests for Bch Two Error Decoder.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('decodes clean and exactly-two-error BCH patterns', () async {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );
    final message = BigInt.from(0x53);
    final encoded = code.encode(message);
    final dut = BchTwoErrorDecoder(Logic(width: code.length), code: code);
    await dut.build();

    final vectors = [
      Vector(
        {'codeword': encoded},
        {
          'correctedCodeword': encoded,
          'message': message,
          'errorDetected': 0,
          'corrected': 0,
          'uncorrectable': 0,
        },
      ),
      Vector(
        {'codeword': encoded ^ (BigInt.one << 3) ^ (BigInt.one << 7)},
        {
          'correctedCodeword': encoded,
          'message': message,
          'errorDetected': 1,
          'corrected': 1,
          'uncorrectable': 0,
        },
      ),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
  });
}
