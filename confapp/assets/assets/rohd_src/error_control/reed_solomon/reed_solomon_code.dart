// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_code.dart
// Implementation of Reed Solomon.
//
// 2026 September 6
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/src/arithmetic/finite_field/binary_extension_field.dart';
import 'package:rohd_hcl/src/arithmetic/finite_field/gf_value.dart';
import 'package:rohd_hcl/src/exceptions.dart';

/// A systematic Reed--Solomon code descriptor and reference encoder.
///
/// Symbols are ordered from the constant polynomial coefficient upward. The
/// descriptor keeps the generator and reference operations independent from
/// any hardware or streaming protocol.
class ReedSolomonCode {
  /// The extension field containing the symbols.
  final BinaryExtensionField field;

  /// Number of transmitted symbols, including parity.
  final int length;

  /// Number of information symbols.
  final int messageSymbols;

  /// Exponent of the first consecutive generator root.
  final int firstRoot;

  /// Number of omitted leading parent-code symbols.
  final int shortening;

  /// The parent code length, equal to the non-zero field-element count.
  late final int fullLength = field.multiplicativeOrder.toInt();

  /// Number of parity symbols.
  int get paritySymbols => length - messageSymbols;

  /// Identifier for RTL built from this code geometry and field.
  String get configurationSignature =>
      'N${length}_K${messageSymbols}_R${firstRoot}_S${shortening}_'
      'F${field.modulus.coefficients.toRadixString(16)}';

  /// Generator polynomial coefficients, constant term first.
  late final List<GfValue> generatorPolynomial = _buildGenerator();

  /// Creates a Reed--Solomon descriptor.
  ReedSolomonCode({
    required this.field,
    required this.length,
    required this.messageSymbols,
    this.firstRoot = 0,
    this.shortening = 0,
  }) {
    if (!field.isPrimitivePolynomial()) {
      throw RohdHclException(
          'Reed-Solomon construction requires a primitive field.');
    }
    if (length < 1 || length > fullLength) {
      throw ArgumentError.value(length, 'length');
    }
    if (messageSymbols < 1 || messageSymbols >= length) {
      throw ArgumentError.value(messageSymbols, 'messageSymbols');
    }
    if (firstRoot < 0 || firstRoot >= fullLength) {
      throw ArgumentError.value(firstRoot, 'firstRoot');
    }
    if (shortening < 0 || shortening > fullLength - length) {
      throw ArgumentError.value(shortening, 'shortening');
    }
    if (shortening > fullLength - length ||
        messageSymbols + shortening > fullLength - paritySymbols) {
      throw ArgumentError.value(shortening, 'shortening');
    }
  }

  /// Encodes [message] systematically into a transmitted codeword.
  List<GfValue> encode(Iterable<GfValue> message) {
    final symbols = message.toList(growable: false);
    if (symbols.length != messageSymbols) {
      throw ArgumentError.value(
          symbols, 'message', 'Expected $messageSymbols symbols.');
    }
    _requireSymbols(symbols);

    final codeword = [
      ...List<GfValue>.filled(paritySymbols, field.zero),
      ...symbols,
    ];
    for (var index = codeword.length - 1;
        index >= generatorPolynomial.length - 1;
        index--) {
      final scale = codeword[index] / generatorPolynomial.last;
      if (scale.isZero) {
        continue;
      }
      for (var coefficient = 0;
          coefficient < generatorPolynomial.length;
          coefficient++) {
        codeword[index - coefficient] += scale *
            generatorPolynomial[generatorPolynomial.length - 1 - coefficient];
      }
    }
    for (var index = 0; index < messageSymbols; index++) {
      codeword[paritySymbols + index] = symbols[index];
    }
    return List<GfValue>.unmodifiable(codeword);
  }

  /// Evaluates consecutive syndromes for [received].
  List<GfValue> syndromes(Iterable<GfValue> received) {
    final symbols = received.toList(growable: false);
    if (symbols.length != length) {
      throw ArgumentError.value(
          symbols, 'received', 'Expected $length symbols.');
    }
    _requireSymbols(symbols);
    return [
      for (var index = 0; index < paritySymbols; index++)
        _evaluate(symbols, firstRoot + index),
    ];
  }

  /// Builds the erasure-locator polynomial for transmitted symbol positions.
  ///
  /// [positions] uses the same ordering as [encode] and [syndromes], with
  /// position zero as the least-significant symbol. The returned coefficients
  /// are ordered from constant term upward and equal
  /// `product(1 + alpha^position * x)`.
  List<GfValue> erasureLocator(Iterable<int> positions) {
    final erasurePositions = _validateErasurePositions(positions);

    var locator = <GfValue>[field.one];
    for (final position in erasurePositions) {
      final location = field.x.pow(BigInt.from(position));
      final next = List<GfValue>.filled(locator.length + 1, field.zero);
      for (var coefficient = 0; coefficient < locator.length; coefficient++) {
        next[coefficient] += locator[coefficient];
        next[coefficient + 1] += locator[coefficient] * location;
      }
      locator = next;
    }
    return List<GfValue>.unmodifiable(locator);
  }

  /// Builds the combined error-and-erasure locator from [received].
  ///
  /// The known [erasures] are removed from the syndrome sequence before
  /// Berlekamp--Massey solves the remaining error locator. The returned
  /// coefficients are ordered from constant term upward.
  List<GfValue> errorLocator(
    Iterable<GfValue> received, {
    Iterable<int> erasures = const [],
  }) {
    final symbols = received.toList(growable: false);
    if (symbols.length != length) {
      throw ArgumentError.value(
        symbols,
        'received',
        'Expected $length symbols.',
      );
    }
    _requireSymbols(symbols);
    final erasurePositions = _validateErasurePositions(erasures);
    if (erasurePositions.length > paritySymbols) {
      throw ArgumentError.value(
        erasures,
        'erasures',
        'The number of erasures cannot exceed the parity-symbol count.',
      );
    }
    final erasure = erasureLocator(erasurePositions);
    final receivedSyndromes = syndromes(symbols);
    final modified = <GfValue>[];
    for (var index = 0; index < paritySymbols; index++) {
      var value = field.zero;
      for (var offset = 0;
          offset < erasure.length && offset <= index;
          offset++) {
        value += erasure[offset] * receivedSyndromes[index - offset];
      }
      modified.add(value);
    }
    final error = _berlekampMassey(modified.skip(erasure.length).toList());
    final combined = _multiplyPolynomials(erasure, error);
    return List<GfValue>.unmodifiable(combined);
  }

  /// Evaluates Forney magnitudes at the supplied error [positions].
  ///
  /// [locator] is ordered from constant term upward and must contain the
  /// combined error-and-erasure locator. The returned values are ordered to
  /// match [positions] and can be XORed into the received symbols.
  List<GfValue> forneyMagnitudes(
    Iterable<GfValue> received,
    List<GfValue> locator,
    Iterable<int> positions,
  ) {
    final symbols = received.toList(growable: false);
    final errorPositions = _validateErasurePositions(positions);
    if (symbols.length != length) {
      throw ArgumentError.value(
          symbols, 'received', 'Expected $length symbols.');
    }
    _requireSymbols(symbols);
    if (locator.isEmpty || locator.length > paritySymbols + 1) {
      throw ArgumentError.value(locator, 'locator');
    }
    _requireSymbols(locator);
    final receivedSyndromes = syndromes(symbols);
    final omega = List<GfValue>.filled(paritySymbols, field.zero);
    for (var left = 0; left < locator.length; left++) {
      for (var right = 0;
          right < receivedSyndromes.length && left + right < omega.length;
          right++) {
        omega[left + right] += locator[left] * receivedSyndromes[right];
      }
    }

    return [
      for (final position in errorPositions)
        _forneyMagnitudeAt(omega, locator, position),
    ];
  }

  /// Applies [magnitudes] at [positions] and returns the corrected codeword.
  List<GfValue> correct(
    Iterable<GfValue> received,
    Iterable<int> positions,
    Iterable<GfValue> magnitudes,
  ) {
    final symbols = received.toList(growable: false);
    final errorPositions = _validateErasurePositions(positions);
    final corrections = magnitudes.toList(growable: false);
    if (symbols.length != length) {
      throw ArgumentError.value(
          symbols, 'received', 'Expected $length symbols.');
    }
    if (corrections.length != errorPositions.length) {
      throw ArgumentError.value(
        corrections,
        'magnitudes',
        'Expected one magnitude per position.',
      );
    }
    _requireSymbols(symbols);
    _requireSymbols(corrections);
    final corrected = List<GfValue>.from(symbols);
    for (var index = 0; index < errorPositions.length; index++) {
      corrected[errorPositions[index]] += corrections[index];
    }
    return List<GfValue>.unmodifiable(corrected);
  }

  List<GfValue> _buildGenerator() {
    var polynomial = <GfValue>[field.one];
    for (var index = 0; index < paritySymbols; index++) {
      final root = field.x.pow(
        BigInt.from((firstRoot + index) % fullLength),
      );
      final next = List<GfValue>.filled(polynomial.length + 1, field.zero);
      for (var coefficient = 0;
          coefficient < polynomial.length;
          coefficient++) {
        next[coefficient] += polynomial[coefficient] * root;
        next[coefficient + 1] += polynomial[coefficient];
      }
      polynomial = next;
    }
    return List<GfValue>.unmodifiable(polynomial);
  }

  GfValue _evaluate(List<GfValue> symbols, int exponent) {
    final root = field.x.pow(BigInt.from(exponent % fullLength));
    var result = field.zero;
    for (var index = symbols.length - 1; index >= 0; index--) {
      result = result * root + symbols[index];
    }
    return result;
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
      final factor = discrepancy / scale;
      final oldLocator = List<GfValue>.from(locator);
      while (locator.length < previous.length + shift) {
        locator.add(field.zero);
      }
      for (var coefficient = 0; coefficient < previous.length; coefficient++) {
        locator[coefficient + shift] -= factor * previous[coefficient];
      }
      if (2 * degree <= index) {
        degree = index + 1 - degree;
        previous = oldLocator;
        scale = discrepancy;
        shift = 1;
      } else {
        shift++;
      }
    }
    return locator.take(degree + 1).toList(growable: false);
  }

  List<GfValue> _multiplyPolynomials(
    List<GfValue> left,
    List<GfValue> right,
  ) {
    final product = List<GfValue>.filled(
      left.length + right.length - 1,
      field.zero,
    );
    for (var leftIndex = 0; leftIndex < left.length; leftIndex++) {
      for (var rightIndex = 0; rightIndex < right.length; rightIndex++) {
        product[leftIndex + rightIndex] += left[leftIndex] * right[rightIndex];
      }
    }
    return product;
  }

  GfValue _forneyMagnitudeAt(
    List<GfValue> omega,
    List<GfValue> locator,
    int position,
  ) {
    final location = field.x.pow(BigInt.from(position));
    final inverseLocation =
        field.x.pow(BigInt.from((fullLength - position) % fullLength));
    var evaluator = field.zero;
    for (var coefficient = omega.length - 1; coefficient >= 0; coefficient--) {
      evaluator = evaluator * inverseLocation + omega[coefficient];
    }
    var derivative = field.zero;
    for (var coefficient = locator.length - 1; coefficient > 0; coefficient--) {
      if (coefficient.isOdd) {
        derivative = derivative * inverseLocation + locator[coefficient];
      } else {
        derivative *= inverseLocation;
      }
    }
    final scale = location.pow(BigInt.from((1 - firstRoot) % fullLength));
    return evaluator * scale / derivative;
  }

  List<int> _validateErasurePositions(Iterable<int> positions) {
    final erasurePositions = positions.toList(growable: false);
    final seen = <int>{};
    for (final position in erasurePositions) {
      if (position < 0 || position >= length) {
        throw ArgumentError.value(position, 'positions',
            'Erasure positions must be within the transmitted codeword.');
      }
      if (!seen.add(position)) {
        throw ArgumentError.value(
          positions,
          'positions',
          'Erasure positions must be unique.',
        );
      }
    }
    return erasurePositions;
  }

  void _requireSymbols(List<GfValue> symbols) {
    for (final symbol in symbols) {
      field.requireCompatible(symbol.field);
    }
  }
}
