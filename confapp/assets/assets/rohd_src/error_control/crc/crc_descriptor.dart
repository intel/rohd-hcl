// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// crc_descriptor.dart
// Parallel CRC recurrence descriptors.
//
// 2026 September 4
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_matrix.dart';
import 'package:rohd_hcl/src/binary_math/recurrence/binary_linear_recurrence_descriptor.dart';
import 'package:rohd_hcl/src/error_control/crc/crc_configuration.dart';
import 'package:rohd_hcl/src/exceptions.dart';

/// Describes a CRC recurrence processing one packed input beat.
/// {@category Error Control}
@immutable
class CrcDescriptor {
  /// CRC policy and polynomial.
  final CrcConfiguration configuration;

  /// Number of input bits processed per advancement.
  final int inputWidth;

  late final BinaryLinearRecurrenceDescriptor _recurrence = _createRecurrence();

  /// Creates a parallel CRC descriptor.
  CrcDescriptor({
    required this.configuration,
    required this.inputWidth,
  }) {
    if (inputWidth <= 0) {
      throw RohdHclException('CRC input width must be positive.');
    }
  }

  /// Width of the CRC state.
  int get width => configuration.width;

  /// The composed state and input recurrence.
  BinaryLinearRecurrenceDescriptor get recurrence => _recurrence;

  /// Advances internal [state] with packed [data].
  BigInt advance(BigInt state, BigInt data) =>
      configuration.advance(state, data, beatWidth: inputWidth);

  /// Finalizes internal [state] into the published CRC.
  BigInt finalize(BigInt state) => configuration.finalize(state);

  BinaryLinearRecurrenceDescriptor _createRecurrence() {
    final stateColumns = [
      for (var bit = 0; bit < width; bit++)
        advance(BigInt.one << bit, BigInt.zero),
    ];
    final inputColumns = [
      for (var bit = 0; bit < inputWidth; bit++)
        advance(BigInt.zero, BigInt.one << bit),
    ];

    return BinaryLinearRecurrenceDescriptor(
      stateMatrix: _columnsToMatrix(stateColumns, rowCount: width),
      inputMatrix: _columnsToMatrix(inputColumns, rowCount: width),
    );
  }

  static BinaryMatrix _columnsToMatrix(
    List<BigInt> columns, {
    required int rowCount,
  }) =>
      BinaryMatrix(
        List<BigInt>.generate(rowCount, (row) {
          var rowMask = BigInt.zero;
          for (var column = 0; column < columns.length; column++) {
            if (((columns[column] >> row) & BigInt.one) != BigInt.zero) {
              rowMask |= BigInt.one << column;
            }
          }
          return rowMask;
        }),
        columnCount: columns.length,
      );

  /// A deterministic signature suitable for generated definition names.
  String get configurationSignature =>
      '${configuration.configurationSignature}_D$inputWidth';

  @override
  bool operator ==(Object other) =>
      other is CrcDescriptor &&
      configuration == other.configuration &&
      inputWidth == other.inputWidth;

  @override
  int get hashCode => Object.hash(configuration, inputWidth);
}
