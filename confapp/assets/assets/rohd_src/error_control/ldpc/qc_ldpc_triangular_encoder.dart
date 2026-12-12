// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// qc_ldpc_triangular_encoder.dart
// Structured systematic encoder for triangular QC-LDPC parity matrices.
//
// 2026 September 19
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_encoder.dart';

/// A systematic QC-LDPC encoder using block-triangular parity substitution.
///
/// [QcLdpcCode.parityBlockColumns] must identify one parity block per base
/// row. Each row's corresponding diagonal block must be a circulant
/// permutation, and later parity blocks must be absent from that row. Earlier
/// parity blocks may participate, forming a lower-triangular parity system.
///
/// Encoding uses circulant wiring and XOR rather than the dense generator
/// matrix used by [LdpcEncoder].
/// {@category Error Control}
class QcLdpcTriangularEncoder extends Module
    implements LdpcEncoderImplementation {
  /// Quasi-cyclic code descriptor used by this encoder.
  @override
  final QcLdpcCode code;

  /// Encoded systematic codeword.
  @override
  Logic get codeword => output('codeword');

  /// Creates a structured QC-LDPC encoder.
  QcLdpcTriangularEncoder(
    Logic message, {
    required this.code,
    super.name = 'qc_ldpc_triangular_encoder',
  }) : super(
          definitionName: 'QcLdpcTriangularEncoder_'
              'N${code.length}_K${code.messageBits}_Z${code.liftingSize}_'
              '${code.configurationSignature}',
        ) {
    if (message.width != code.messageBits) {
      throw PortWidthMismatchException(message, code.messageBits);
    }
    if (code.parityBlockColumns.length != code.baseRowCount) {
      throw ArgumentError(
        'Structured encoding requires one configured parity block per '
        'base-matrix row.',
      );
    }
    final parityBlocks = code.parityBlockColumns;
    for (var row = 0; row < code.baseRowCount; row++) {
      if (code.baseMatrix[row][parityBlocks[row]] < 0) {
        throw ArgumentError(
          'Parity block ${parityBlocks[row]} must be present in base row $row.',
        );
      }
      for (var later = row + 1; later < parityBlocks.length; later++) {
        if (code.baseMatrix[row][parityBlocks[later]] >= 0) {
          throw ArgumentError(
            'Configured parity blocks must form a lower-triangular system.',
          );
        }
      }
    }

    final localMessage = addInput('message', message, width: code.messageBits);
    final messageBaseColumns = [
      for (var column = 0; column < code.baseColumnCount; column++)
        if (!parityBlocks.contains(column)) column,
    ];
    final blocks = <int, Logic>{};
    for (var index = 0; index < messageBaseColumns.length; index++) {
      blocks[messageBaseColumns[index]] = localMessage.slice(
        (index + 1) * code.liftingSize - 1,
        index * code.liftingSize,
      );
    }

    for (var row = 0; row < code.baseRowCount; row++) {
      Logic checkContribution = Const(0, width: code.liftingSize);
      for (var column = 0; column < code.baseColumnCount; column++) {
        if (column == parityBlocks[row]) {
          continue;
        }
        final shift = code.baseMatrix[row][column];
        if (shift < 0) {
          continue;
        }
        final block = blocks[column];
        if (block == null) {
          throw ArgumentError(
            'Base row $row depends on parity block $column before it is '
            'available.',
          );
        }
        checkContribution =
            (checkContribution | Const(0, width: code.liftingSize)) ^
                _circulantContribution(block, shift, code.liftingSize);
      }
      final diagonalShift = code.baseMatrix[row][parityBlocks[row]];
      blocks[parityBlocks[row]] = _inverseCirculantContribution(
        checkContribution,
        diagonalShift,
        code.liftingSize,
      ).named('${name}_parity_block_$row');
    }

    addOutput('codeword', width: code.length) <=
        [
          for (var column = 0; column < code.baseColumnCount; column++)
            blocks[column]!,
        ].rconcat();
  }

  static Logic _circulantContribution(
    Logic block,
    int shift,
    int liftingSize,
  ) =>
      [
        for (var row = 0; row < liftingSize; row++)
          block[(row + shift) % liftingSize],
      ].rconcat();

  static Logic _inverseCirculantContribution(
    Logic contribution,
    int shift,
    int liftingSize,
  ) =>
      [
        for (var column = 0; column < liftingSize; column++)
          contribution[(column - shift) % liftingSize],
      ].rconcat();
}

/// Structured QC-LDPC encoder implementation for triangular parity blocks.
final triangularQcLdpcEncoderFunctor = LdpcEncoderFunctor(
  identity: 'qcTriangular',
  build: ({required message, required code, required name}) {
    if (code is! QcLdpcCode) {
      throw ArgumentError.value(
        code,
        'code',
        'The QC triangular encoder requires QcLdpcCode.',
      );
    }
    return QcLdpcTriangularEncoder(message, code: code, name: name);
  },
);
