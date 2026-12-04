// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// grouped_parity.dart
// Implementation of Grouped Parity.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Adds one parity bit for each consecutive group of data bits.
///
/// The first code bit protects the least-significant [groupSize] data bits.
/// The final group may contain fewer bits.
/// {@category Error Control}
class GroupedParityTransmitter<T extends Logic>
    extends ErrorCheckingTransmitter<T> {
  /// Number of data bits protected by each parity bit.
  final int groupSize;

  /// Whether each data group and its check bit have odd parity.
  ///
  /// Defaults to even parity.
  final bool oddParity;

  /// Creates a grouped-parity transmitter.
  GroupedParityTransmitter(
    super.data, {
    this.groupSize = 8,
    this.oddParity = false,
    super.name = 'grouped_parity_tx',
    super.reserveName,
    super.reserveDefinitionName,
    String? definitionName,
  }) : super(
          codeWidth: _codeWidth(data.width, groupSize),
          definitionName: definitionName ??
              schemaQualifiedDefinitionName(
                'GroupedParityTransmitter_W${data.width}_G${groupSize}_'
                '${oddParity ? 'Odd_' : ''}',
                [data],
              ),
        );

  static int _codeWidth(int dataWidth, int groupSize) {
    if (groupSize <= 0) {
      throw RohdHclException('groupSize must be greater than zero.');
    }
    return (dataWidth + groupSize - 1) ~/ groupSize;
  }

  @override
  @protected
  Logic calculateCode() {
    final bits = data.packed;
    final evenCode = [
      for (var start = 0; start < data.width; start += groupSize)
        bits.getRange(start, (start + groupSize).clamp(0, data.width)).xor(),
    ].rconcat();
    return oddParity ? ~evenCode : evenCode;
  }
}

/// Checks one parity bit for each consecutive data group.
/// {@category Error Control}
class GroupedParityReceiver<T extends Logic> extends ErrorCheckingReceiver<T> {
  /// Number of data bits protected by each parity bit.
  final int groupSize;

  /// Whether each data group and its check bit have odd parity.
  ///
  /// Defaults to even parity.
  final bool oddParity;

  /// Creates a grouped-parity receiver.
  GroupedParityReceiver(
    super.transmission, {
    super.dataSchema,
    this.groupSize = 8,
    this.oddParity = false,
    super.name = 'grouped_parity_rx',
    super.reserveName,
    super.reserveDefinitionName,
    String? definitionName,
  }) : super(
          codeWidth: _codeWidth(transmission.width, groupSize),
          supportsErrorCorrection: false,
          definitionName: definitionName ??
              schemaQualifiedDefinitionName(
                'GroupedParityReceiver_W${transmission.width}_G${groupSize}_'
                '${oddParity ? 'Odd_' : ''}',
                [if (dataSchema != null) dataSchema],
              ),
        );

  static int _codeWidth(int transmissionWidth, int groupSize) {
    if (groupSize <= 0) {
      throw RohdHclException('groupSize must be greater than zero.');
    }
    final codeWidth = (transmissionWidth + groupSize) ~/ (groupSize + 1);
    if (codeWidth <= 0 || transmissionWidth - codeWidth <= 0) {
      throw RohdHclException('Transmission must contain data and parity bits.');
    }
    return codeWidth;
  }

  @override
  @protected
  Logic calculateCorrectableError() => Const(0);

  @override
  @protected
  T? calculateCorrectedData() => null;

  @override
  @protected
  Logic calculateUncorrectableError() {
    final mismatches = [
      for (var start = 0; start < rawData.width; start += groupSize)
        rawData
                .getRange(start, (start + groupSize).clamp(0, rawData.width))
                .xor() ^
            code[start ~/ groupSize] ^
            Const(oddParity),
    ];
    return mismatches.rconcat().or();
  }
}
