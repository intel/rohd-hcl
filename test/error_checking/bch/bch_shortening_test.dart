// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_shortening_test.dart
// Tests for Bch Shortening.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/src/arithmetic/finite_field/binary_extension_field.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_polynomial.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_code.dart';
import 'package:test/test.dart';

void main() {
  test('shortens BCH(15,7,5) while preserving the parent generator', () {
    final parent = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );
    final shortened = BchCode(
      field: parent.field,
      designedDistance: 5,
      shortening: 2,
    );
    final message = BigInt.from(0x1f);
    final expected = parent.encode(message) &
        ((BigInt.one << shortened.length) - BigInt.one);

    expect(shortened.fullLength, equals(parent.length));
    expect(shortened.length, equals(parent.length - 2));
    expect(shortened.messageBits, equals(parent.messageBits - 2));
    expect(shortened.generatorPolynomial, equals(parent.generatorPolynomial));
    expect(shortened.encode(message), equals(expected));
    expect(
        shortened
            .decodeSingleError(
              shortened.encode(message) ^ (BigInt.one << 3),
            )
            .message,
        equals(message));
  });
}
