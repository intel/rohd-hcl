// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// crc_standard.dart
// Common cyclic redundancy check profiles.
//
// 2026 September 4
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/src/binary_math/algebra/binary_polynomial.dart';

/// Cataloged CRC parameter sets and `"123456789"` check values.
/// {@category Error Control}
enum CrcStandard {
  /// CRC-8/SMBUS.
  crc8Smbus(
    width: 8,
    polynomialExponents: [8, 2, 1, 0],
    check: 0xf4,
    residue: 0,
  ),

  /// CRC-16/ARC.
  crc16Arc(
    width: 16,
    polynomialExponents: [16, 15, 2, 0],
    reflectInput: true,
    reflectOutput: true,
    check: 0xbb3d,
    residue: 0,
  ),

  /// CRC-16/IBM-3740.
  crc16Ibm3740(
    width: 16,
    polynomialExponents: [16, 12, 5, 0],
    initialValue: 0xffff,
    check: 0x29b1,
    residue: 0,
  ),

  /// CRC-32/ISO-HDLC.
  crc32IsoHdlc(
    width: 32,
    polynomialExponents: [32, 26, 23, 22, 16, 12, 11, 10, 8, 7, 5, 4, 2, 1, 0],
    initialValue: 0xffffffff,
    reflectInput: true,
    reflectOutput: true,
    finalXor: 0xffffffff,
    check: 0xcbf43926,
    residue: 0xdebb20e3,
  );

  /// Width of the CRC register.
  final int width;

  final List<int> _polynomialExponents;

  /// Initial register value.
  final int initialValue;

  /// Whether each input beat is consumed least-significant bit first.
  final bool reflectInput;

  /// Whether the final register orientation is reflected.
  final bool reflectOutput;

  /// Value XORed with the oriented final register.
  final int finalXor;

  /// CRC of the ASCII bytes `"123456789"`.
  final int check;

  /// Standard residue after processing a valid codeword.
  final int residue;

  /// Creates a catalog entry.
  const CrcStandard({
    required this.width,
    required List<int> polynomialExponents,
    required this.check,
    required this.residue,
    this.initialValue = 0,
    this.reflectInput = false,
    this.reflectOutput = false,
    this.finalXor = 0,
  }) : _polynomialExponents = polynomialExponents;

  /// The full characteristic polynomial, including its leading coefficient.
  BinaryPolynomial get polynomial =>
      BinaryPolynomial.fromExponents(_polynomialExponents);
}
