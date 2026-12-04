// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ecc.dart
// Error correcting code hardware generators.
//
// 2024 January 18
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:math';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

String _hammingDefinitionName(String name, Logic? schema) =>
    schema == null || schema.runtimeType == Logic || schema is Const
        ? name
        : schemaQualifiedDefinitionName('${name}_', [schema]);

/// Type of Hamming code, with different characteristics for error correction,
/// error detection, and number of check bits required.
/// {@category Error Control}
enum HammingType {
  /// Single error correction (SEC), but cannot detect double bit errors.
  sec._(hasExtraParityBit: false, hasCorrection: true),

  /// Double error detection (DED): can detect up to double-bit errors, but
  /// performs no correction.
  sedded._(hasExtraParityBit: false, hasCorrection: false),

  /// Single error correction, double error detection (SECDED).
  secded._(hasExtraParityBit: true, hasCorrection: true),

  /// Triple error detection (TED), can detect up to triple-bit errors, but
  /// performs no correction.
  seddedted._(hasExtraParityBit: true, hasCorrection: false);

  /// Indicates whether this type requires an additional parity bit.
  final bool hasExtraParityBit;

  /// Indicates whether this type supports correction of errors.
  final bool hasCorrection;

  /// Constructs a [HammingType] with the given characteristics.
  const HammingType._(
      {required this.hasExtraParityBit, required this.hasCorrection});

  /// The number of extra parity bits required for this type.
  int get _extraParityBits => hasExtraParityBit ? 1 : 0;
}

/// A transmitter for data which generates a Hamming code for error detection
/// and possibly correction.
/// {@category Error Control}
class HammingEccTransmitter<T extends Logic>
    extends ErrorCheckingTransmitter<T> {
  /// The type of Hamming code to use.
  final HammingType hammingType;

  /// Creates a [transmission] which includes a [code] that protects [data] with
  /// the specified [hammingType].
  HammingEccTransmitter(
    super.data, {
    super.name = 'hamming_ecc_tx',
    this.hammingType = HammingType.sec,
    super.reserveName,
    super.reserveDefinitionName,
    String? definitionName,
  }) : super(
            definitionName: definitionName ??
                _hammingDefinitionName(
                  'HammingEccTransmitter_W${data.width}_${hammingType.name}',
                  data,
                ),
            codeWidth:
                _parityBitsRequired(data.width) + hammingType._extraParityBits);

  /// Calculates the number of parity bits required for a Hamming code to
  /// protect [dataWidth] bits.
  static int _parityBitsRequired(int dataWidth) {
    var m = 0;
    double k;
    do {
      m++;
      k = pow(2, m) - m - 1;
    } while (k < dataWidth);
    return m;
  }

  @override
  @protected
  Logic calculateCode() {
    final payloadBits =
        data.packed.named('payloadBits', naming: Naming.reserved);
    final hammingCodeWidth = code.width - hammingType._extraParityBits;
    final parityRows = List<BigInt>.filled(hammingCodeWidth, BigInt.zero);
    var dataIdx = 0;
    for (var i = 1;
        i <= transmission.width - hammingType._extraParityBits;
        i++) {
      if (!i.isPowerOfTwo) {
        for (var p = 0; p < hammingCodeWidth; p++) {
          if ((i & (1 << p)) != 0) {
            parityRows[p] |= BigInt.one << dataIdx;
          }
        }
        dataIdx++;
      }
    }

    var calculatedCode = BinaryLinearTransform(
      payloadBits,
      matrix: BinaryMatrix(parityRows, columnCount: data.width),
      name: 'hammingParityTransform',
    ).result;

    if (hammingType.hasExtraParityBit) {
      // extra parity bit is calculated by calculating parity across entire rest
      // of the transmission
      final pExtra = Logic(name: 'pExtra')
        ..gets(ParityTransmitter([calculatedCode, payloadBits].concat()).code);
      calculatedCode = [pExtra, calculatedCode].concat();
    }

    return calculatedCode;
  }
}

/// A receiver for transmissions sent with a Hamming code for error detection
/// and possibly correction.
///
/// [Schematic](https://intel.github.io/rohd-hcl/hamming_ecc_receiver_sec.html)
/// {@category Error Control}
class HammingEccReceiver<T extends Logic> extends ErrorCheckingReceiver<T> {
  /// The type of Hamming code to use to understand the original [transmission].
  final HammingType hammingType;

  /// A typed view of the decoded data and error-correction result.
  ///
  /// Its data field preserves the schema of [correctedData], or [originalData]
  /// when correction is unsupported.
  late final BlockDecodeStatus<T> decodeStatus;

  /// The Hamming syndrome identifying a single-bit error position.
  ///
  /// A value of zero indicates that the Hamming parity checks all passed. For a
  /// single-bit error in the Hamming-protected region, the value is the
  /// one-based encoded bit position.
  Logic get syndrome => output('syndrome');

  /// Consumes a [transmission] which includes a [code] that can check whether
  /// the [originalData] contains errors and possibly correct it to
  /// [correctedData], depending on the specified [hammingType].
  HammingEccReceiver(super.transmission,
      {super.name = 'hamming_ecc_rx',
      super.dataSchema,
      this.hammingType = HammingType.sec,
      super.reserveName,
      super.reserveDefinitionName,
      String? definitionName})
      : super(
          codeWidth:
              _validatedCodeWidth(transmission.width, hammingType: hammingType),
          definitionName: definitionName ??
              _hammingDefinitionName(
                'HammingEccReceiver_W${transmission.width}_${hammingType.name}',
                dataSchema,
              ),
          supportsErrorCorrection: hammingType.hasCorrection,
        ) {
    final syndrome = addOutput(
      'syndrome',
      width: code.width - hammingType._extraParityBits,
    );
    final tx = HammingEccTransmitter(rawData, hammingType: hammingType);
    final hammingCode =
        hammingType.hasExtraParityBit ? code.getRange(0, -1) : code;
    final expectedHammingCode =
        tx.hammingType.hasExtraParityBit ? tx.code.getRange(0, -1) : tx.code;

    syndrome <= hammingCode ^ expectedHammingCode;
    final hammingError = syndrome.or();

    final hammingTransmissionWidth =
        transmission.width - hammingType._extraParityBits;

    if (hammingType.hasCorrection) {
      final correction =
          Logic(name: 'correction', width: hammingTransmissionWidth)
            ..gets(
              (Const(1, width: hammingTransmissionWidth + 1) << syndrome)
                  .getRange(1),
            );

      final encodingToDataMap = _encodingToData();

      _correctedData <=
          [
            for (var i = 1; i <= hammingTransmissionWidth; i++)
              if (encodingToDataMap.containsKey(i))
                Logic(name: 'd${encodingToDataMap[i]! + 1}')
                  ..gets(rawData[encodingToDataMap[i]] ^ correction[i - 1])
          ].rconcat();
    }

    Logic? extraErr;
    if (hammingType.hasExtraParityBit) {
      extraErr = ParityReceiver(transmission).uncorrectableError;
    }

    switch (hammingType) {
      case HammingType.sec:
        _correctableError <= hammingError;
        _uncorrectableError <= Const(0);
      case HammingType.sedded:
        _correctableError <= Const(0);
        _uncorrectableError <= hammingError;
      case HammingType.secded:
        // error location(s) -> meaning
        //  ---------------- | ----------------
        // extra & !hamming  -> bit flip on extra parity, hamming can ignore
        //                      correctable single-bit
        // extra & hamming   -> error on hamming region occurred,
        //                      correctable single-bit
        // !extra & !hamming -> no error
        // !extra & hamming  -> extra parity has no error, but hamming does
        //                      double-bit error, uncorrectable
        _correctableError <= extraErr!;
        _uncorrectableError <= ~extraErr & hammingError;
      case HammingType.seddedted:
        _correctableError <= Const(0);
        _uncorrectableError <= extraErr! | hammingError;
    }

    final decoded = correctedData ?? originalData;
    decodeStatus = addTypedOutput(
      'decodeStatus',
      BlockDecodeStatus(
        cloneTypedPayload(decoded, name: 'data'),
        syndromeWidth: syndrome.width,
        correctionCountWidth: 1,
      ).clone,
    );
    connectPackedPayload(decodeStatus.data, decoded.packed);
    decodeStatus.syndrome <= syndrome;
    decodeStatus.errorDetected <= error;
    decodeStatus.corrected <= correctableError;
    decodeStatus.uncorrectable <= uncorrectableError;
    decodeStatus.correctionCount <= correctableError;
  }

  /// The number of Hamming code bits that must have been included in a
  /// transmission of [transmissionWidth], not including any extra parity bit.
  static int _codeWidthFromTransmissionWidth(int transmissionWidth) =>
      (transmissionWidth + 1).log2Ceil;

  static int _validatedCodeWidth(
    int transmissionWidth, {
    required HammingType hammingType,
  }) {
    final hammingTransmissionWidth =
        transmissionWidth - hammingType._extraParityBits;
    final hammingCodeWidth =
        _codeWidthFromTransmissionWidth(hammingTransmissionWidth);
    final dataWidth = hammingTransmissionWidth - hammingCodeWidth;
    if (dataWidth <= 0 ||
        HammingEccTransmitter._parityBitsRequired(dataWidth) !=
            hammingCodeWidth) {
      throw RohdHclException(
        'Transmission width $transmissionWidth is not valid for '
        '${hammingType.name} Hamming ECC.',
      );
    }
    return hammingCodeWidth + hammingType._extraParityBits;
  }

  /// Builds a mapping from Hamming bits encoding to data position (1-indexed).
  Map<int, int> _encodingToData() {
    final mapping = <int, int>{};
    var dataIdx = 0;
    final hammingTransmissionWidth =
        transmission.width - hammingType._extraParityBits;
    for (var encodedIdx = 1;
        encodedIdx <= hammingTransmissionWidth;
        encodedIdx++) {
      if (!encodedIdx.isPowerOfTwo) {
        mapping[encodedIdx] = dataIdx++;
      }
    }
    return mapping;
  }

  @override
  @protected
  Logic calculateCorrectableError() => _correctableError;
  late final Logic _correctableError = Logic();

  @override
  @protected
  T? calculateCorrectedData() =>
      hammingType.hasCorrection ? _correctedData : null;
  late final T _correctedData =
      originalData.cloneTyped(name: 'correctedPayload');

  @override
  @protected
  Logic calculateUncorrectableError() => _uncorrectableError;
  late final Logic _uncorrectableError = Logic();
}
