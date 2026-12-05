// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_test.dart
// Tests for Bch.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('builds the primitive BCH(15,7,5) generator and encodes messages', () {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );

    expect(code.length, equals(15));
    expect(code.parityBits, equals(8));
    expect(code.messageBits, equals(7));
    expect(code.generatorPolynomial.coefficients,
        equals(BigInt.parse('1d1', radix: 16)));

    final encoded = code.encode(BigInt.from(0x53));
    expect(encoded.bitLength, lessThanOrEqualTo(15));
    expect(BinaryPolynomial(encoded) % code.generatorPolynomial,
        equals(BinaryPolynomial.zero));
  });

  test('rejects messages wider than the BCH payload', () {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );

    expect(
        () => code.encode(BigInt.one << code.messageBits), throwsArgumentError);
  });
}
