// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_test.dart
// Tests for Reed Solomon.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('systematically encodes and evaluates a shortened RS code', () {
    final field = BinaryExtensionField(
      modulus: BinaryPolynomial.fromBinary('1011'),
    );
    final code = ReedSolomonCode(
      field: field,
      length: 6,
      messageSymbols: 4,
      shortening: 1,
    );
    final message = [
      field.elementFromInt(1),
      field.elementFromInt(2),
      field.elementFromInt(4),
      field.elementFromInt(3),
    ];

    final encoded = code.encode(message);
    expect(encoded.length, equals(6));
    expect(code.syndromes(encoded), everyElement(field.zero));

    final received = [...encoded];
    received[2] += field.one;
    expect(
        code.syndromes(received).any((syndrome) => !syndrome.isZero), isTrue);
  });

  test('builds an erasure locator with roots at erased positions', () {
    final field = BinaryExtensionField(
      modulus: BinaryPolynomial.fromBinary('1011'),
    );
    final code = ReedSolomonCode(
      field: field,
      length: 6,
      messageSymbols: 4,
    );

    final locator = code.erasureLocator([1, 4]);
    expect(locator.length, equals(3));
    expect(locator.first, equals(field.one));

    for (final position in [1, 4]) {
      final root = field.x
          .pow(BigInt.from((code.fullLength - position) % code.fullLength));
      var value = field.zero;
      for (var coefficient = locator.length - 1;
          coefficient >= 0;
          coefficient--) {
        value = value * root + locator[coefficient];
      }
      expect(value.isZero, isTrue, reason: 'position=$position');
    }
  });

  test('rejects duplicate and out-of-range erasures', () {
    final field = BinaryExtensionField(
      modulus: BinaryPolynomial.fromBinary('1011'),
    );
    final code = ReedSolomonCode(
      field: field,
      length: 6,
      messageSymbols: 4,
    );

    expect(() => code.erasureLocator([2, 2]), throwsArgumentError);
    expect(() => code.erasureLocator([-1]), throwsArgumentError);
    expect(() => code.erasureLocator([6]), throwsArgumentError);
    expect(
      () => code.errorLocator(List.filled(code.length, field.zero),
          erasures: [0, 1, 2, 3, 4]),
      throwsArgumentError,
    );
  });

  test('builds a combined error-and-erasure locator', () {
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
    received[1] += field.one;
    received[4] += field.elementFromInt(2);
    final locator = code.errorLocator(received, erasures: [4]);

    expect(locator.length, equals(3));
    for (final position in [1, 4]) {
      final root = field.x
          .pow(BigInt.from((code.fullLength - position) % code.fullLength));
      var value = field.zero;
      for (var coefficient = locator.length - 1;
          coefficient >= 0;
          coefficient--) {
        value = value * root + locator[coefficient];
      }
      expect(value.isZero, isTrue, reason: 'position=$position');
    }
  });

  test('evaluates Forney magnitudes for injected symbol errors', () {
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
    final locator = code.erasureLocator(positions);
    expect(
      code.forneyMagnitudes(received, locator, positions),
      equals(magnitudes),
    );
  });
}
