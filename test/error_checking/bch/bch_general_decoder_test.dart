// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_general_decoder_test.dart
// Tests for Bch General Decoder.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/src/arithmetic/finite_field/binary_extension_field.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_polynomial.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_code.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_general_decoder.dart';
import 'package:test/test.dart';

void main() {
  test('decodes one compact capacity-three vector', () async {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('1011'),
      ),
      designedDistance: 7,
    );
    final message = BigInt.zero;
    final encoded = code.encode(message);
    final received =
        encoded ^ (BigInt.one << 1) ^ (BigInt.one << 2) ^ (BigInt.one << 4);
    final oracle = code.decode(received, correctionCapacity: 3);
    final dut = BchGeneralDecoder(
      Logic(width: code.length),
      code: code,
      correctionCapacity: 3,
    );
    await dut.build();
    await SimCompare.checkFunctionalVector(
      dut,
      [
        Vector(
          {'codeword': received},
          {
            'correctedCodeword': oracle.codeword,
            'message': oracle.message,
            'errorDetected': 1,
            'corrected': 1,
            'uncorrectable': 0,
          },
        ),
      ],
    );
  });
}
