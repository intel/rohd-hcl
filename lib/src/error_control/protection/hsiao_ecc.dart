// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// hsiao_ecc.dart
// Implementation of Hsiao Ecc.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

String _hsiaoDefinitionName(String type, int dataWidth, int parityWidth) =>
    'HsiaoEcc$type' '_W${dataWidth}_P$parityWidth';

/// Generates a distance-4 Hsiao-style SECDED code.
///
/// Data occupies the least-significant bits. Hsiao parity bits follow it and
/// the overall parity bit is the most-significant bit.
/// {@category Error Control}
class HsiaoEccTransmitter<T extends Logic> extends ErrorCheckingTransmitter<T> {
  /// Number of Hsiao check bits, excluding the overall parity bit.
  final int parityWidth;

  /// Creates a Hsiao SECDED transmitter.
  HsiaoEccTransmitter(
    super.data, {
    super.name = 'hsiao_ecc_tx',
    super.reserveName,
    super.reserveDefinitionName,
    String? definitionName,
  })  : parityWidth = _parityWidth(data.width),
        super(
          codeWidth: _parityWidth(data.width) + 1,
          definitionName: definitionName ??
              schemaQualifiedDefinitionName(
                _hsiaoDefinitionName(
                    'Transmitter', data.width, _parityWidth(data.width)),
                [data],
              ),
        );

  @override
  Logic calculateCode() {
    final payload = data.packed;
    final matrix = _hsiaoMatrix(data.width, parityWidth);
    final parity = BinaryLinearTransform(
      payload,
      matrix: matrix,
      name: 'hsiaoParityTransform',
    ).result;
    final overall = ParityTransmitter([parity, payload].concat()).code;
    return [overall, parity].concat();
  }
}

/// Receives and corrects a Hsiao SECDED codeword.
/// {@category Error Control}
class HsiaoEccReceiver<T extends Logic> extends ErrorCheckingReceiver<T> {
  /// Number of Hsiao check bits, excluding the overall parity bit.
  final int parityWidth;

  /// Hsiao syndrome identifying a corrupted code-column.
  Logic get syndrome => output('syndrome');

  /// Typed decode status for the received block.
  late final BlockDecodeStatus<T> decodeStatus;

  /// Creates a Hsiao SECDED receiver.
  HsiaoEccReceiver(
    super.transmission, {
    super.dataSchema,
    super.name = 'hsiao_ecc_rx',
    super.reserveName,
    super.reserveDefinitionName,
    String? definitionName,
  })  : parityWidth = _parityWidth(_dataWidth(transmission.width)),
        super(
          codeWidth: _parityWidth(_dataWidth(transmission.width)) + 1,
          supportsErrorCorrection: true,
          definitionName: definitionName ??
              schemaQualifiedDefinitionName(
                _hsiaoDefinitionName(
                  'Receiver',
                  _dataWidth(transmission.width),
                  _parityWidth(_dataWidth(transmission.width)),
                ),
                [if (dataSchema != null) dataSchema],
              ),
        ) {
    final syndrome = addOutput('syndrome', width: parityWidth);
    final parity = code.getRange(0, parityWidth);
    final expectedParity = HsiaoEccTransmitter(
      rawData,
      name: 'hsiao_expected',
    ).code.getRange(0, parityWidth);
    syndrome <= parity ^ expectedParity;

    final overallError = ParityReceiver(transmission).uncorrectableError;
    final syndromeNonzero = syndrome.or();
    final correction = Logic(width: originalData.width);
    final columns = _hsiaoColumns(originalData.width, parityWidth);
    correction <=
        [
          for (var dataIndex = 0; dataIndex < originalData.width; dataIndex++)
            syndrome.eq(Const(columns[dataIndex], width: parityWidth)),
        ].rconcat();
    connectPackedPayload(_correctedData, rawData ^ correction);

    _correctableError <= overallError;
    _uncorrectableError <= ~overallError & syndromeNonzero;

    decodeStatus = addTypedOutput(
      'decodeStatus',
      BlockDecodeStatus(
        cloneTypedPayload(correctedData!, name: 'data'),
        syndromeWidth: parityWidth,
        correctionCountWidth: 1,
      ).clone,
    );
    connectPackedPayload(decodeStatus.data, correctedData!.packed);
    decodeStatus.syndrome <= syndrome;
    decodeStatus.errorDetected <= error;
    decodeStatus.corrected <= correctableError;
    decodeStatus.uncorrectable <= uncorrectableError;
    decodeStatus.correctionCount <= correctableError;
  }

  @override
  Logic calculateCorrectableError() => _correctableError;

  @override
  T calculateCorrectedData() => _correctedData;

  @override
  Logic calculateUncorrectableError() => _uncorrectableError;

  late final Logic _correctableError = Logic();
  late final Logic _uncorrectableError = Logic();
  late final T _correctedData =
      cloneTypedPayload(originalData, name: 'correctedPayload');
}

int _dataWidth(int transmissionWidth) {
  final parityWidth = _parityWidthFromTransmission(transmissionWidth);
  final dataWidth = transmissionWidth - parityWidth - 1;
  if (dataWidth <= 0 || _parityWidth(dataWidth) != parityWidth) {
    throw RohdHclException(
      'Transmission width $transmissionWidth is not valid for Hsiao SECDED.',
    );
  }
  return dataWidth;
}

int _parityWidthFromTransmission(int transmissionWidth) {
  for (var parityWidth = 1; parityWidth < transmissionWidth; parityWidth++) {
    final dataWidth = transmissionWidth - parityWidth - 1;
    if (dataWidth > 0 && _parityWidth(dataWidth) == parityWidth) {
      return parityWidth;
    }
  }
  throw RohdHclException(
      'Transmission width $transmissionWidth is not valid for Hsiao SECDED.');
}

int _parityWidth(int dataWidth) {
  if (dataWidth <= 0) {
    throw RohdHclException('Data width must be greater than zero.');
  }
  var width = 1;
  while (_oddColumns(width) < dataWidth + width) {
    width++;
  }
  return width;
}

int _oddColumns(int width) {
  var count = 0;
  for (var value = 1; value < (1 << width); value++) {
    if (_populationCount(value).isOdd && _populationCount(value) > 1) {
      count++;
    }
  }
  return count;
}

BinaryMatrix _hsiaoMatrix(int dataWidth, int parityWidth) {
  final columns = _hsiaoColumns(dataWidth, parityWidth);
  final rows = <BigInt>[];
  for (var row = 0; row < parityWidth; row++) {
    var bits = BigInt.zero;
    for (var column = 0; column < dataWidth; column++) {
      if ((columns[column] & (1 << row)) != 0) {
        bits |= BigInt.one << column;
      }
    }
    rows.add(bits);
  }
  return BinaryMatrix(rows, columnCount: dataWidth);
}

List<int> _hsiaoColumns(int dataWidth, int parityWidth) {
  final columns = <int>[];
  for (var value = 1;
      value < (1 << parityWidth) && columns.length < dataWidth;
      value++) {
    if (_populationCount(value).isOdd && _populationCount(value) > 1) {
      columns.add(value);
    }
  }
  return columns;
}

int _populationCount(int value) {
  var count = 0;
  while (value != 0) {
    count++;
    value &= value - 1;
  }
  return count;
}
