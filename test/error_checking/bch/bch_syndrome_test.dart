// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_syndrome_test.dart
// Tests for Bch Syndrome.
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

  test('encoded codewords have zero consecutive syndromes', () {
    final syndromes = code.syndromes(code.encode(BigInt.from(0x53)));
    expect(syndromes, hasLength(4));
    expect(syndromes.every((syndrome) => syndrome.isZero), isTrue);
  });

  test('single-bit errors produce root-dependent syndromes', () {
    const errorPosition = 3;
    final received =
        code.encode(BigInt.from(0x53)) ^ (BigInt.one << errorPosition);
    final syndromes = code.syndromes(received);

    for (var index = 0; index < syndromes.length; index++) {
      final rootExponent = code.firstRoot + index;
      final expected = code.field.x.pow(
        BigInt.from((rootExponent * errorPosition) % code.length),
      );
      expect(syndromes[index], equals(expected));
    }
  });

  test('rejects codewords wider than the BCH code', () {
    expect(
        () => code.syndromes(BigInt.one << code.length), throwsArgumentError);
  });
}
