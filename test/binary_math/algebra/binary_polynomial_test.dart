// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// binary_polynomial_test.dart
// Tests for polynomials over GF(2).
//
// 2026 December 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('constructs coefficients and formats terms', () {
    final polynomial = BinaryPolynomial.fromExponents(const [0, 1, 3]);

    expect(polynomial.coefficients, BigInt.from(0xb));
    expect(polynomial.degree, 3);
    expect(polynomial.coefficient(2), isFalse);
    expect(polynomial.toString(), 'x^3 + x + 1');
  });

  test('parses arbitrary-width binary and hexadecimal literals', () {
    final binary =
        BinaryPolynomial.fromBinary('1_00000000_00000000_00000000_00001011');
    final hexadecimal = BinaryPolynomial.fromHex('1_0000_000b');

    expect(binary, hexadecimal);
    expect(
        BinaryPolynomial.fromBinary('_1011_'), BinaryPolynomial.fromHex('b'));
    expect(binary.degree, 32);
    expect(binary.coefficient(3), isTrue);
    expect(binary.coefficient(2), isFalse);
  });

  test('parses explicit ROHD radix strings', () {
    final polynomial = BinaryPolynomial.fromRadixString("9'h11d");

    expect(polynomial.degree, 8);
    expect(polynomial.coefficients, BigInt.from(0x11d));
    for (final literal in ["9'b100011101", "9'q10131", "9'o435", "9'd285"]) {
      expect(BinaryPolynomial.fromRadixString(literal), polynomial);
    }
  });

  test('parses arbitrary-width ROHD values without retaining leading width',
      () {
    final coefficients = (BigInt.one << 64) | BigInt.from(0xb);
    final value = LogicValue.ofBigInt(coefficients, 80);
    final fromValue = BinaryPolynomial.fromLogicValue(value);
    final fromRoundTrip = BinaryPolynomial.fromRadixString(
        value.toRadixString(radix: 16, leadingZeros: true));

    expect(fromValue.coefficients, coefficients);
    expect(fromValue.degree, 64);
    expect(fromRoundTrip, fromValue);
  });

  test('converts coefficients to explicitly sized ROHD values', () {
    final polynomial = BinaryPolynomial.fromBinary('001011');

    expect(polynomial.packedWidth, 4);
    expect(polynomial.toLogicValue(), LogicValue.ofString('1011'));
    expect(polynomial.toLogicValue(width: 6), LogicValue.ofString('001011'));
    expect(polynomial.toConst(width: 6).value, LogicValue.ofString('001011'));
    expect(BinaryPolynomial.zero.toLogicValue(), LogicValue.zero);
  });

  test('adds and multiplies over GF(2)', () {
    final left = BinaryPolynomial.fromExponents(const [1, 0]);
    final right = BinaryPolynomial.fromExponents(const [2, 1]);

    expect(left + right, BinaryPolynomial.fromExponents(const [2, 0]));
    expect(
      left * right,
      BinaryPolynomial.fromExponents(const [3, 1]),
      reason: '(x + 1)(x^2 + x) = x^3 + x over GF(2)',
    );
  });

  test('divides with quotient and remainder', () {
    final dividend = BinaryPolynomial.fromExponents(const [4, 1, 0]);
    final divisor = BinaryPolynomial.fromExponents(const [2, 1, 0]);
    final division = dividend.divide(divisor);

    expect(division.quotient, BinaryPolynomial.fromExponents(const [2, 1]));
    expect(division.remainder, BinaryPolynomial.one);
    expect(
      division.quotient * divisor + division.remainder,
      dividend,
    );
  });

  test('computes greatest common divisor and derivative', () {
    final common = BinaryPolynomial.fromExponents(const [1, 0]);
    final left = common * BinaryPolynomial.fromExponents(const [2, 1, 0]);
    final right = common * BinaryPolynomial.fromExponents(const [3, 1, 0]);
    final polynomial = BinaryPolynomial.fromExponents(const [5, 4, 3, 2, 1]);

    expect(left.gcd(right), common);
    expect(
      polynomial.derivative(),
      BinaryPolynomial.fromExponents(const [4, 2, 0]),
    );
  });

  test('raises polynomials modulo another polynomial', () {
    final polynomial = BinaryPolynomial.fromBinary('10');
    final modulus = BinaryPolynomial.fromBinary('1011');

    expect(
      polynomial.modPow(BigInt.from(7), modulus),
      BinaryPolynomial.one,
    );
    expect(
      polynomial.modPow(BigInt.zero, BinaryPolynomial.one),
      BinaryPolynomial.zero,
    );
  });

  test('evaluates at both GF(2) elements', () {
    final polynomial = BinaryPolynomial.fromExponents(const [4, 1, 0]);

    expect(polynomial.evaluate(x: false), isTrue);
    expect(polynomial.evaluate(x: true), isTrue);
  });

  test('rejects invalid construction and division', () {
    expect(
      () => BinaryPolynomial(BigInt.from(-1)),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => BinaryPolynomial.fromExponents(const [-1]),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => BinaryPolynomial.one.divide(BinaryPolynomial.zero),
      throwsA(isA<RohdHclException>()),
    );
    for (final literal in ['', '10 01', '102']) {
      expect(
        () => BinaryPolynomial.fromBinary(literal),
        throwsA(isA<RohdHclException>()),
        reason: 'literal=$literal',
      );
    }
    expect(
      () => BinaryPolynomial.fromHex('fg'),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => BinaryPolynomial.fromRadixString("4'b10xz"),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => BinaryPolynomial.fromRadixString("3'hf"),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => BinaryPolynomial.fromLogicValue(LogicValue.ofString('10xz')),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => BinaryPolynomial.fromBinary('100').toLogicValue(width: 2),
      throwsA(isA<RohdHclException>()),
    );
  });
}
