// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_decode_test.dart
// Tests for Bch Decode.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  late BchCode code;

  setUp(() {
    code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );
  });

  test('decodes a clean codeword without reporting an error', () {
    final received = code.encode(BigInt.from(0x53));
    final result = code.decodeSingleError(received);

    expect(result.message, equals(BigInt.from(0x53)));
    expect(result.status.errorDetected, isFalse);
    expect(result.status.corrected, isFalse);
    expect(result.status.uncorrectable, isFalse);
  });

  test('locates and corrects a single-bit error', () {
    final encoded = code.encode(BigInt.from(0x53));
    final result = code.decodeSingleError(encoded ^ (BigInt.one << 3));

    expect(result.codeword, equals(encoded));
    expect(result.message, equals(BigInt.from(0x53)));
    expect(result.status.errorDetected, isTrue);
    expect(result.status.corrected, isTrue);
    expect(result.status.uncorrectable, isFalse);
  });

  test('reports a double-bit error as uncorrectable', () {
    final encoded = code.encode(BigInt.from(0x53));
    final result =
        code.decodeSingleError(encoded ^ (BigInt.one << 3) ^ (BigInt.one << 7));

    expect(result.status.errorDetected, isTrue);
    expect(result.status.corrected, isFalse);
    expect(result.status.uncorrectable, isTrue);
  });
}
