// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_encoder.dart
// Implementation of Reed Solomon Encoder.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_linear_transform.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_matrix.dart';
import 'package:rohd_hcl/src/error_control/reed_solomon/reed_solomon_code.dart';

/// A combinational systematic Reed--Solomon encoder.
///
/// Message symbols and codeword symbols are packed least-significant symbol
/// first. The generated codeword places parity symbols in the low positions.
class ReedSolomonEncoder extends Module {
  /// Packed systematic codeword.
  Logic get codeword => output('codeword');

  /// Creates a combinational RS encoder.
  ReedSolomonEncoder(
    Logic message, {
    required ReedSolomonCode code,
    super.name = 'reed_solomon_encoder',
  }) : super(
          definitionName:
              'ReedSolomonEncoder_N${code.length}_K${code.messageSymbols}',
        ) {
    final width = code.field.degree;
    final messageWidth = code.messageSymbols * width;
    if (message.width != messageWidth) {
      throw PortWidthMismatchException(message, messageWidth);
    }
    final localMessage = addInput('message', message, width: messageWidth);
    final generator = code.generatorPolynomial;
    final paritySymbols = code.paritySymbols;
    final parityWidth = paritySymbols * width;
    final basis = [
      for (var bit = 0; bit < width; bit++)
        code.field.element(BigInt.one << bit),
    ];
    // For a monic generator, x^paritySymbols reduces to its low coefficients.
    var remainder = generator.take(paritySymbols).toList();
    final parityColumns = <BigInt>[];
    for (var symbol = 0; symbol < code.messageSymbols; symbol++) {
      for (final element in basis) {
        var column = BigInt.zero;
        for (var index = 0; index < paritySymbols; index++) {
          column |= (element * remainder[index]).value << (width * index);
        }
        parityColumns.add(column);
      }
      final leading = remainder.last;
      remainder = [
        for (var index = 0; index < paritySymbols; index++)
          (index == 0 ? code.field.zero : remainder[index - 1]) +
              leading * generator[index],
      ];
    }
    final parity = BinaryLinearTransform(
      localMessage,
      matrix: BinaryMatrix(parityColumns, columnCount: parityWidth).transpose(),
    ).result;
    addOutput('codeword', width: code.length * width) <=
        [localMessage, parity].concat();
  }
}
