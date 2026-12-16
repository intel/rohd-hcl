// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_code.dart
// Implementation of Bch Code.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/src/arithmetic/finite_field/binary_extension_field.dart';
import 'package:rohd_hcl/src/arithmetic/finite_field/gf_value.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_polynomial.dart';
import 'package:rohd_hcl/src/error_control/protection/codec_conformance.dart';
import 'package:rohd_hcl/src/exceptions.dart';

/// A primitive, narrow-sense binary BCH code descriptor.
///
/// The descriptor provides generator-polynomial construction and a systematic
/// software encoder. Hardware encoder and decoder stages can reuse the same
/// descriptor and independently compare against [encode].
class BchCode {
  /// The extension field used to define the BCH roots.
  final BinaryExtensionField field;

  /// The designed minimum distance.
  final int designedDistance;

  /// The exponent of the first consecutive BCH root.
  final int firstRoot;

  /// Number of leading information/codeword positions shortened away.
  final int shortening;

  /// The unshortened parent BCH code length.
  late final int fullLength = field.multiplicativeOrder.toInt();

  /// The code length `2^m - 1`.
  late final int length = fullLength - shortening;

  /// The generator polynomial over GF(2).
  late final BinaryPolynomial generatorPolynomial = _buildGeneratorPolynomial();

  /// The number of parity bits.
  int get parityBits => generatorPolynomial.degree;

  /// The number of systematic message bits.
  int get messageBits => length - parityBits;

  /// Identifier for RTL built from this code geometry and field.
  String get configurationSignature => 'N${length}_K${messageBits}_'
      'D${designedDistance}_R${firstRoot}_'
      'F${field.modulus.coefficients.toRadixString(16)}';

  /// Creates a BCH code descriptor.
  BchCode({
    required this.field,
    required this.designedDistance,
    this.firstRoot = 1,
    this.shortening = 0,
  }) {
    if (!field.isPrimitivePolynomial()) {
      throw RohdHclException('BCH construction requires a primitive field.');
    }
    if (designedDistance < 2) {
      throw ArgumentError.value(designedDistance, 'designedDistance');
    }
    if (shortening < 0 || shortening >= fullLength) {
      throw ArgumentError.value(shortening, 'shortening');
    }
    if (shortening > 0 && shortening > messageBits) {
      throw ArgumentError.value(
        shortening,
        'shortening',
        'Cannot shorten more information bits than the parent code has.',
      );
    }
    if (firstRoot < 0 || firstRoot >= fullLength) {
      throw ArgumentError.value(firstRoot, 'firstRoot');
    }
    if (designedDistance > fullLength) {
      throw ArgumentError.value(designedDistance, 'designedDistance');
    }
  }

  /// Encodes a message polynomial systematically.
  BigInt encode(BigInt message) {
    if (message.isNegative || message.bitLength > messageBits) {
      throw ArgumentError.value(message, 'message');
    }

    final shifted = BinaryPolynomial(message << parityBits);
    final remainder = shifted % generatorPolynomial;
    return (shifted.coefficients | remainder.coefficients) &
        ((BigInt.one << length) - BigInt.one);
  }

  /// Evaluates the consecutive BCH syndromes of a received codeword.
  ///
  /// The returned values correspond to roots
  /// `alpha^firstRoot` through `alpha^(firstRoot + designedDistance - 2)`.
  List<GfValue> syndromes(BigInt codeword) {
    if (codeword.isNegative || codeword.bitLength > length) {
      throw ArgumentError.value(codeword, 'codeword');
    }

    return [
      for (var root = firstRoot;
          root < firstRoot + designedDistance - 1;
          root++)
        _evaluateAt(codeword, root % fullLength),
    ];
  }

  /// Builds an error-locator polynomial from received-word syndromes.
  ///
  /// The locator is constructed with Berlekamp--Massey using the requested
  /// number of correctable errors. Its coefficients are ordered from constant
  /// term upward.
  BchErrorLocator errorLocator(
    BigInt received, {
    int? correctionCapacity,
  }) {
    final capacity = correctionCapacity ?? (designedDistance - 1) ~/ 2;
    if (capacity < 1) {
      throw ArgumentError.value(correctionCapacity, 'correctionCapacity');
    }
    final sequence = [
      for (var index = 0; index < capacity * 2; index++)
        _evaluateAt(received, (firstRoot + index) % fullLength),
    ];
    final locator = _berlekampMassey(sequence);
    final degree = locator.length - 1;
    return BchErrorLocator(
      coefficients: locator,
      degree: degree,
      valid: degree > 0 && degree <= capacity,
    );
  }

  /// Decodes up to the BCH correction capacity using Berlekamp--Massey and
  /// Chien search.
  ///
  /// The default capacity is the guaranteed BCH capacity
  /// `floor((designedDistance - 1) / 2)`. Patterns with too many errors or
  /// with an invalid locator are returned as uncorrectable.
  BchDecodeResult decode(BigInt received, {int? correctionCapacity}) {
    final capacity = correctionCapacity ?? (designedDistance - 1) ~/ 2;
    if (capacity < 1) {
      throw ArgumentError.value(correctionCapacity, 'correctionCapacity');
    }
    final receivedSyndromes = [
      for (var index = 0; index < capacity * 2; index++)
        _evaluateAt(received, (firstRoot + index) % fullLength),
    ];
    if (receivedSyndromes.every((syndrome) => syndrome.isZero)) {
      return BchDecodeResult(
        codeword: received,
        message: received >> parityBits,
        status: const CodecOracleStatus(),
      );
    }

    final locator = _berlekampMassey(receivedSyndromes);
    final errorCount = locator.length - 1;
    if (errorCount < 1 || errorCount > capacity) {
      return _uncorrectableResult(received);
    }

    final errorPositions = <int>[];
    for (var position = 0; position < length; position++) {
      final inverseRoot =
          field.x.pow(BigInt.from((fullLength - position) % fullLength));
      var value = field.zero;
      for (var coefficient = locator.length - 1;
          coefficient >= 0;
          coefficient--) {
        value *= inverseRoot;
        value += locator[coefficient];
      }
      if (value.isZero) {
        errorPositions.add(position);
      }
    }
    if (errorPositions.length != errorCount) {
      return _uncorrectableResult(received);
    }

    var corrected = received;
    for (final position in errorPositions) {
      corrected ^= BigInt.one << position;
    }
    return BchDecodeResult(
      codeword: corrected,
      message: corrected >> parityBits,
      status: const CodecOracleStatus(errorDetected: true, corrected: true),
    );
  }

  /// Decodes zero or one bit error and reports other patterns as uncorrectable.
  BchDecodeResult decodeSingleError(BigInt received) {
    final receivedSyndromes = syndromes(received);
    if (receivedSyndromes.every((syndrome) => syndrome.isZero)) {
      return BchDecodeResult(
        codeword: received,
        message: received >> parityBits,
        status: const CodecOracleStatus(),
      );
    }

    for (var position = 0; position < length; position++) {
      final candidate =
          field.x.pow(BigInt.from((firstRoot * position) % fullLength));
      if (receivedSyndromes.first != candidate) {
        continue;
      }
      final expected = [
        for (var index = 0; index < receivedSyndromes.length; index++)
          field.x.pow(
            BigInt.from(((firstRoot + index) * position) % fullLength),
          ),
      ];
      var matches = true;
      for (var index = 0; index < expected.length; index++) {
        if (receivedSyndromes[index] != expected[index]) {
          matches = false;
          break;
        }
      }
      if (matches) {
        final corrected = received ^ (BigInt.one << position);
        return BchDecodeResult(
          codeword: corrected,
          message: corrected >> parityBits,
          status: const CodecOracleStatus(
            errorDetected: true,
            corrected: true,
          ),
        );
      }
    }

    return BchDecodeResult(
      codeword: received,
      message: received >> parityBits,
      status: const CodecOracleStatus(
        errorDetected: true,
        uncorrectable: true,
      ),
    );
  }

  List<GfValue> _berlekampMassey(List<GfValue> sequence) {
    final locator = <GfValue>[field.one];
    var previous = <GfValue>[field.one];
    var degree = 0;
    var shift = 1;
    var scale = field.one;

    for (var index = 0; index < sequence.length; index++) {
      var discrepancy = sequence[index];
      for (var coefficient = 1;
          coefficient <= degree && coefficient < locator.length;
          coefficient++) {
        discrepancy += locator[coefficient] * sequence[index - coefficient];
      }
      if (discrepancy.isZero) {
        shift++;
        continue;
      }

      final previousLocator = List<GfValue>.from(locator);
      final factor = discrepancy / scale;
      while (locator.length < previous.length + shift) {
        locator.add(field.zero);
      }
      for (var coefficient = 0; coefficient < previous.length; coefficient++) {
        locator[coefficient + shift] += factor * previous[coefficient];
      }
      if (2 * degree <= index) {
        degree = index + 1 - degree;
        previous = previousLocator;
        scale = discrepancy;
        shift = 1;
      } else {
        shift++;
      }
    }
    return locator;
  }

  BchDecodeResult _uncorrectableResult(BigInt received) => BchDecodeResult(
        codeword: received,
        message: received >> parityBits,
        status: const CodecOracleStatus(
          errorDetected: true,
          uncorrectable: true,
        ),
      );

  BinaryPolynomial _buildGeneratorPolynomial() {
    var generator = BinaryPolynomial.one;
    final covered = <int>{};
    for (var root = firstRoot;
        root < firstRoot + designedDistance - 1;
        root++) {
      final exponent = root % fullLength;
      if (!covered.contains(exponent)) {
        final coset = _cyclotomicCoset(exponent);
        covered.addAll(coset);
        generator *= _minimalPolynomial(coset);
      }
    }

    return generator;
  }

  Set<int> _cyclotomicCoset(int exponent) {
    final coset = <int>{};
    var current = exponent;
    while (coset.add(current)) {
      current = (current * 2) % fullLength;
    }
    return coset;
  }

  BinaryPolynomial _minimalPolynomial(Set<int> coset) {
    var coefficients = <GfValue>[field.one];
    for (final exponent in coset) {
      final root = field.x.pow(BigInt.from(exponent));
      final next = List<GfValue>.filled(
        coefficients.length + 1,
        field.zero,
      );
      for (var index = 0; index < coefficients.length; index++) {
        next[index] = next[index] + (coefficients[index] * root);
        next[index + 1] = next[index + 1] + coefficients[index];
      }
      coefficients = next;
    }

    var polynomial = BigInt.zero;
    for (var index = 0; index < coefficients.length; index++) {
      final coefficient = coefficients[index];
      if (coefficient == field.one) {
        polynomial |= BigInt.one << index;
      } else if (!coefficient.isZero) {
        throw RohdHclException(
            'BCH minimal polynomial coefficient is not binary.');
      }
    }
    return BinaryPolynomial(polynomial);
  }

  GfValue _evaluateAt(BigInt polynomial, int exponent) {
    final point = field.x.pow(BigInt.from(exponent));
    var result = field.zero;
    for (var index = fullLength - 1; index >= 0; index--) {
      result *= point;
      if (((polynomial >> index) & BigInt.one) == BigInt.one) {
        result += field.one;
      }
    }

    return result;
  }
}

/// Software result for the BCH single-error decoder.
class BchDecodeResult {
  /// Corrected or original received codeword.
  final BigInt codeword;

  /// Systematic message extracted from [codeword].
  final BigInt message;

  /// Decoder status.
  final CodecOracleStatus status;

  /// Creates a BCH decode result.
  const BchDecodeResult({
    required this.codeword,
    required this.message,
    required this.status,
  });
}

/// Software error-locator result produced by Berlekamp--Massey.
class BchErrorLocator {
  /// Locator coefficients ordered from constant term upward.
  final List<GfValue> coefficients;

  /// Degree of the locator polynomial.
  final int degree;

  /// Whether the degree fits the requested correction capacity.
  final bool valid;

  /// Creates an error-locator result.
  BchErrorLocator({
    required List<GfValue> coefficients,
    required this.degree,
    required this.valid,
  }) : coefficients = List.unmodifiable(coefficients);
}
