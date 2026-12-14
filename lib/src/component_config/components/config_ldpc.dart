// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// config_ldpc.dart
// Configurator for LDPC encoders and min-sum decoders.
//
// 2026 October 25
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:convert';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Available arbitrary-matrix and quasi-cyclic LDPC implementations.
enum LdpcArchitecture {
  /// Combinational arbitrary-matrix encoder.
  encoder,

  /// Framed arbitrary-matrix encoder.
  readyValidEncoder,

  /// Flooding min-sum decoder.
  minSumDecoder,

  /// Lower-triangular quasi-cyclic encoder.
  qcEncoder,

  /// Partially parallel, layered quasi-cyclic decoder.
  qcLayeredDecoder,

  /// Layered quasi-cyclic decoder with banked synchronous state memories.
  qcMemoryLayeredDecoder,
}

/// Configures LDPC code geometry and encoder or soft-decision decoder hardware.
/// {@category Component Config}
class LdpcConfigurator extends Configurator {
  /// Hardware architecture, including its code representation.
  final architectureKnob = ChoiceConfigKnob(
    LdpcArchitecture.values,
    value: LdpcArchitecture.encoder,
    choiceLabels: const {
      LdpcArchitecture.encoder: 'Encoder',
      LdpcArchitecture.readyValidEncoder: 'Encoder (Ready/Valid)',
      LdpcArchitecture.minSumDecoder: 'Min-Sum Decoder',
      LdpcArchitecture.qcEncoder: 'QC Triangular Encoder',
      LdpcArchitecture.qcLayeredDecoder: 'QC Layered Min-Sum Decoder',
      LdpcArchitecture.qcMemoryLayeredDecoder:
          'QC Memory-Backed Layered Min-Sum Decoder',
    },
  );

  /// Number of columns in an arbitrary binary parity-check matrix.
  final lengthKnob = PositiveIntConfigKnob(value: 4);

  /// Comma-separated integer row bitmasks, with optional hexadecimal prefixes.
  final parityRowsKnob = StringConfigKnob(value: '0x7, 0xb');

  /// JSON rectangular matrix of circulant shifts; -1 means no circulant.
  final baseMatrixKnob = StringConfigKnob(value: '[[0,1,0]]');

  /// Size of each circulant block.
  final liftingSizeKnob = PositiveIntConfigKnob(value: 2);

  /// JSON list of parity block columns in base-row order.
  final parityBlockColumnsKnob = StringConfigKnob(value: '[2]');

  /// Number of lifted checks processed concurrently.
  final parallelismKnob = PositiveIntConfigKnob(value: 1);

  /// Width of one signed soft-decision log-likelihood ratio.
  final llrWidthKnob = IntConfigKnob(value: 3, minValue: 3);

  /// Maximum decoder iteration count.
  final maxIterationsKnob = PositiveIntConfigKnob(value: 2);

  /// Numerator of the min-sum normalization factor.
  final normalizationNumeratorKnob = PositiveIntConfigKnob(value: 1);

  /// Power-of-two denominator exponent of the normalization factor.
  final normalizationShiftKnob = NonNegativeIntConfigKnob(value: 0);

  /// Offset subtracted from check-message magnitudes.
  final offsetKnob = NonNegativeIntConfigKnob(value: 0);

  bool get _qc => {
        LdpcArchitecture.qcEncoder,
        LdpcArchitecture.qcLayeredDecoder,
        LdpcArchitecture.qcMemoryLayeredDecoder,
      }.contains(architectureKnob.value);

  bool get _decoder => {
        LdpcArchitecture.minSumDecoder,
        LdpcArchitecture.qcLayeredDecoder,
        LdpcArchitecture.qcMemoryLayeredDecoder,
      }.contains(architectureKnob.value);

  @override
  String get name => 'LDPC';

  @override
  ComponentCategory get category => ComponentCategory.errorControl;

  @override
  String get subcategory => 'ldpc';

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Architecture': architectureKnob,
        if (!_qc) ...{
          'Codeword Bits': lengthKnob,
          'Parity-Check Rows': parityRowsKnob,
        } else ...{
          'QC Base Matrix (JSON)': baseMatrixKnob,
          'Lifting Size': liftingSizeKnob,
          'Parity Block Columns (JSON)': parityBlockColumnsKnob,
          if (_decoder) 'Parallelism': parallelismKnob,
        },
        if (_decoder) ...{
          'LLR Width': llrWidthKnob,
          'Maximum Iterations': maxIterationsKnob,
          'Normalization Numerator': normalizationNumeratorKnob,
          'Normalization Shift': normalizationShiftKnob,
          'Offset': offsetKnob,
        },
      };

  List<int> _integerList(Object? value, String parameter) {
    if (value is! List<Object?> || value.any((element) => element is! int)) {
      throw ArgumentError.value(
          value, parameter, 'Expected a JSON integer list.');
    }
    return value.whereType<int>().toList();
  }

  QcLdpcCode _qcCode() {
    final matrix = jsonDecode(baseMatrixKnob.value) as Object?;
    if (matrix is! List<Object?>) {
      throw ArgumentError.value(
        matrix,
        'QC Base Matrix',
        'Expected a JSON matrix of integer shifts.',
      );
    }
    return QcLdpcCode(
      baseMatrix: [
        for (final row in matrix) _integerList(row, 'QC Base Matrix row'),
      ],
      liftingSize: liftingSizeKnob.value,
      parityBlockColumns: _integerList(
        jsonDecode(parityBlockColumnsKnob.value),
        'Parity Block Columns',
      ),
    );
  }

  LdpcCode _binaryCode() {
    final rows = parityRowsKnob.value.split(',');
    final values = <BigInt>[];
    for (final row in rows) {
      final value = BigInt.tryParse(row.trim());
      if (value == null) {
        throw ArgumentError.value(
          row,
          'Parity-Check Rows',
          'Expected comma-separated integer bitmasks.',
        );
      }
      values.add(value);
    }
    return LdpcCode(
      parityCheckMatrix: BinaryMatrix(values, columnCount: lengthKnob.value),
    );
  }

  @override
  Module createModule() {
    final code = _qc ? _qcCode() : _binaryCode();
    final upstream = ReadyValidCodecInterface(
      Logic(
          width:
              _decoder ? code.length * llrWidthKnob.value : code.messageBits),
    );
    final downstream = ReadyValidCodecInterface(
      Logic(width: _decoder ? code.messageBits : code.length),
    );
    final clk = Logic(name: 'clk');
    final reset = Logic(name: 'reset');
    switch (architectureKnob.value) {
      case LdpcArchitecture.encoder:
        return LdpcEncoder(Logic(width: code.messageBits), code: code);
      case LdpcArchitecture.readyValidEncoder:
        return ReadyValidLdpcEncoder(
          code: code,
          upstream: upstream,
          downstream: downstream,
        );
      case LdpcArchitecture.minSumDecoder:
        return ReadyValidLdpcMinSumDecoder(
          clk: clk,
          reset: reset,
          code: code,
          llrWidth: llrWidthKnob.value,
          maxIterations: maxIterationsKnob.value,
          normalizationNumerator: normalizationNumeratorKnob.value,
          normalizationShift: normalizationShiftKnob.value,
          offset: offsetKnob.value,
          upstream: upstream,
          downstream: downstream,
        );
      case LdpcArchitecture.qcEncoder:
      case LdpcArchitecture.qcLayeredDecoder:
      case LdpcArchitecture.qcMemoryLayeredDecoder:
        // QC architectures construct this exact descriptor above so schedules
        // and decoders share the same code identity.
        final qcCode = code as QcLdpcCode;
        if (architectureKnob.value == LdpcArchitecture.qcEncoder) {
          return QcLdpcTriangularEncoder(
            Logic(width: code.messageBits),
            code: qcCode,
          );
        }
        final schedule = QcLdpcLayerSchedule(
          code: qcCode,
          parallelism: parallelismKnob.value,
        );
        if (architectureKnob.value == LdpcArchitecture.qcLayeredDecoder) {
          return ReadyValidQcLdpcLayeredMinSumDecoder(
            clk: clk,
            reset: reset,
            code: qcCode,
            schedule: schedule,
            llrWidth: llrWidthKnob.value,
            maxIterations: maxIterationsKnob.value,
            normalizationNumerator: normalizationNumeratorKnob.value,
            normalizationShift: normalizationShiftKnob.value,
            offset: offsetKnob.value,
            upstream: upstream,
            downstream: downstream,
          );
        }
        return ReadyValidQcLdpcMemoryLayeredMinSumDecoder(
          clk: clk,
          reset: reset,
          code: qcCode,
          schedule: schedule,
          llrWidth: llrWidthKnob.value,
          maxIterations: maxIterationsKnob.value,
          normalizationNumerator: normalizationNumeratorKnob.value,
          normalizationShift: normalizationShiftKnob.value,
          offset: offsetKnob.value,
          upstream: upstream,
          downstream: downstream,
        );
    }
  }
}
