// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// crc_configuration.dart
// Cyclic redundancy check policy and reference computation.
//
// 2026 September 4
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_polynomial.dart';
import 'package:rohd_hcl/src/error_control/crc/crc_standard.dart';
import 'package:rohd_hcl/src/exceptions.dart';

/// Configures CRC polynomial, initialization, reflection, and finalization.
///
/// [polynomial] includes its leading coefficient. [reflectInput] controls the
/// traversal of each input beat. [reflectOutput] describes the published CRC
/// orientation relative to the conventional non-reflected polynomial.
/// {@category Error Control}
@immutable
class CrcConfiguration {
  /// The full CRC characteristic polynomial.
  final BinaryPolynomial polynomial;

  /// Initial register state.
  final BigInt initialValue;

  /// Whether each input beat is consumed least-significant bit first.
  final bool reflectInput;

  /// Whether the published CRC is reflected.
  final bool reflectOutput;

  /// Final XOR applied after output orientation.
  final BigInt finalXor;

  /// Optional catalog check value for the ASCII bytes `"123456789"`.
  final BigInt? check;

  /// Optional catalog residue.
  final BigInt? residue;

  /// Creates a custom CRC configuration.
  CrcConfiguration({
    required this.polynomial,
    BigInt? initialValue,
    this.reflectInput = false,
    this.reflectOutput = false,
    BigInt? finalXor,
    this.check,
    this.residue,
  })  : initialValue = initialValue ?? BigInt.zero,
        finalXor = finalXor ?? BigInt.zero {
    if (polynomial.degree <= 0 || !polynomial.coefficient(0)) {
      throw RohdHclException(
        'CRC polynomial must have positive degree and a non-zero constant.',
      );
    }
    for (final (name, value) in [
      ('initialValue', this.initialValue),
      ('finalXor', this.finalXor),
      ('check', check),
      ('residue', residue),
    ]) {
      if (value != null && (value.isNegative || value > mask)) {
        throw RohdHclException(
          'CRC $name $value does not fit in $width bits.',
        );
      }
    }
  }

  /// Creates a configuration from a cataloged [standard].
  factory CrcConfiguration.standard(CrcStandard standard) => CrcConfiguration(
        polynomial: standard.polynomial,
        initialValue: BigInt.from(standard.initialValue),
        reflectInput: standard.reflectInput,
        reflectOutput: standard.reflectOutput,
        finalXor: BigInt.from(standard.finalXor),
        check: BigInt.from(standard.check),
        residue: BigInt.from(standard.residue),
      );

  /// Width of the CRC register.
  int get width => polynomial.degree;

  /// A mask covering the CRC register.
  BigInt get mask => (BigInt.one << width) - BigInt.one;

  /// Advances [state] with one bit in serialized arrival order.
  BigInt advanceBit(BigInt state, {required bool bit}) {
    _validateState(state);
    if (reflectInput) {
      final feedback = state.isOdd ^ bit;
      state >>= 1;
      if (feedback) {
        state ^= _reflectedPolynomial;
      }
    } else {
      final feedback =
          (((state >> (width - 1)) & BigInt.one) != BigInt.zero) ^ bit;
      state = (state << 1) & mask;
      if (feedback) {
        state ^= polynomial.coefficients & mask;
      }
    }
    return state;
  }

  /// Advances [state] with one packed input [beat].
  ///
  /// Reflected configurations consume bit zero first. Non-reflected
  /// configurations consume the most-significant bit first.
  BigInt advance(BigInt state, BigInt beat, {required int beatWidth}) {
    if (beatWidth <= 0) {
      throw RohdHclException('CRC beat width must be positive.');
    }
    if (beat.isNegative || beat >= (BigInt.one << beatWidth)) {
      throw RohdHclException(
        'CRC input $beat does not fit in $beatWidth bits.',
      );
    }
    final bitIndices = reflectInput
        ? List<int>.generate(beatWidth, (index) => index)
        : List<int>.generate(beatWidth, (index) => beatWidth - 1 - index);
    for (final bitIndex in bitIndices) {
      state = advanceBit(
        state,
        bit: ((beat >> bitIndex) & BigInt.one) != BigInt.zero,
      );
    }
    return state;
  }

  /// Finalizes an internal [state] into the published checksum.
  BigInt finalize(BigInt state) {
    _validateState(state);
    final oriented =
        reflectOutput == reflectInput ? state : _reflect(state, width);
    return oriented ^ finalXor;
  }

  /// Computes the CRC of conventional unsigned bytes.
  BigInt checksumBytes(Iterable<int> bytes) => finalize(remainderBytes(bytes));

  /// Computes the internal unfinalized remainder of unsigned [bytes].
  BigInt remainderBytes(Iterable<int> bytes) {
    var state = initialValue;
    for (final byte in bytes) {
      if (byte < 0 || byte > 0xff) {
        throw RohdHclException('CRC byte $byte is outside the range 0 to 255.');
      }
      state = advance(state, BigInt.from(byte), beatWidth: 8);
    }
    return state;
  }

  BigInt get _reflectedPolynomial =>
      _reflect(polynomial.coefficients & mask, width);

  void _validateState(BigInt state) {
    if (state.isNegative || state > mask) {
      throw RohdHclException('CRC state $state does not fit in $width bits.');
    }
  }

  static BigInt _reflect(BigInt value, int width) {
    var reflected = BigInt.zero;
    for (var bit = 0; bit < width; bit++) {
      if (((value >> bit) & BigInt.one) != BigInt.zero) {
        reflected |= BigInt.one << (width - 1 - bit);
      }
    }
    return reflected;
  }

  /// A deterministic signature suitable for generated definition names.
  String get configurationSignature =>
      'P${polynomial.coefficients.toRadixString(16)}_'
      'I${initialValue.toRadixString(16)}_'
      'RI${reflectInput ? 1 : 0}_RO${reflectOutput ? 1 : 0}_'
      'X${finalXor.toRadixString(16)}';

  @override
  bool operator ==(Object other) =>
      other is CrcConfiguration &&
      polynomial == other.polynomial &&
      initialValue == other.initialValue &&
      reflectInput == other.reflectInput &&
      reflectOutput == other.reflectOutput &&
      finalXor == other.finalXor &&
      check == other.check &&
      residue == other.residue;

  @override
  int get hashCode => Object.hash(
        polynomial,
        initialValue,
        reflectInput,
        reflectOutput,
        finalXor,
        check,
        residue,
      );
}
