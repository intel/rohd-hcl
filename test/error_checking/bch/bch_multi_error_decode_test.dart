// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_multi_error_decode_test.dart
// Tests for Bch Multi Error Decode.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('corrects two errors with Berlekamp--Massey and Chien search', () {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );
    final message = BigInt.from(0x53);
    final encoded = code.encode(message);
    final received = encoded ^ (BigInt.one << 3) ^ (BigInt.one << 7);

    final result = code.decode(received);

    expect(result.codeword, equals(encoded));
    expect(result.message, equals(message));
    expect(result.status.errorDetected, isTrue);
    expect(result.status.corrected, isTrue);
    expect(result.status.uncorrectable, isFalse);
  });

  test('exposes a reusable two-error locator oracle', () {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );
    final encoded = code.encode(BigInt.from(0x53));
    final locator = code.errorLocator(
      encoded ^ (BigInt.one << 3) ^ (BigInt.one << 7),
    );

    expect(locator.degree, equals(2));
    expect(locator.valid, isTrue);
    expect(locator.coefficients.first, equals(code.field.one));
  });

  test('reports an over-capacity pattern as uncorrectable', () {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );
    final encoded = code.encode(BigInt.from(0x53));
    final received =
        encoded ^ (BigInt.one << 1) ^ (BigInt.one << 3) ^ (BigInt.one << 7);

    final result = code.decode(received);

    expect(result.status.errorDetected, isTrue);
    expect(result.status.corrected, isFalse);
    expect(result.status.uncorrectable, isTrue);
  });
}
