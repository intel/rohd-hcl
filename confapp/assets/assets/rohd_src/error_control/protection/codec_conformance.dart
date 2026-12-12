// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// codec_conformance.dart
// Implementation of Codec Conformance.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

/// Immutable software-side vectors for framed codec conformance tests.
///
/// These types deliberately contain no ROHD signals, so the same vectors can
/// drive a reference implementation and a hardware implementation.
class CodecOracleBeat {
  /// Packed payload value.
  final BigInt data;

  /// Whether this beat starts a frame.
  final bool start;

  /// Whether this beat ends a frame.
  final bool last;

  /// Creates one software codec beat.
  CodecOracleBeat({
    required this.data,
    this.start = false,
    this.last = false,
  }) {
    if (data.isNegative) {
      throw ArgumentError.value(data, 'data');
    }
  }
}

/// Software-observable completion status for one codec frame.
class CodecOracleStatus {
  /// Whether any error was detected.
  final bool errorDetected;

  /// Whether an error was corrected.
  final bool corrected;

  /// Whether the result is not guaranteed to be correct.
  final bool uncorrectable;

  /// Number of iterations used by the oracle.
  final int iterationCount;

  /// Creates an oracle completion status.
  const CodecOracleStatus({
    this.errorDetected = false,
    this.corrected = false,
    this.uncorrectable = false,
    this.iterationCount = 0,
  })  : assert(
          !(corrected && uncorrectable),
          'A corrected beat cannot also be uncorrectable.',
        ),
        assert(iterationCount >= 0, 'Iteration count must be non-negative.');
}

/// A complete input/output vector for one framed codec transaction.
class CodecConformanceVector {
  /// Input beats presented to the codec.
  final List<CodecOracleBeat> input;

  /// Expected output beats from the codec.
  final List<CodecOracleBeat> output;

  /// Expected completion status.
  final CodecOracleStatus status;

  /// Width of each packed payload.
  final int dataWidth;

  /// Creates and validates a codec conformance vector.
  CodecConformanceVector({
    required Iterable<CodecOracleBeat> input,
    required Iterable<CodecOracleBeat> output,
    required this.status,
    required this.dataWidth,
  })  : input = List<CodecOracleBeat>.unmodifiable(input),
        output = List<CodecOracleBeat>.unmodifiable(output) {
    if (dataWidth <= 0) {
      throw ArgumentError.value(dataWidth, 'dataWidth');
    }
    final limit = BigInt.one << dataWidth;
    for (final beat in [...this.input, ...this.output]) {
      if (beat.data >= limit) {
        throw ArgumentError(
            'Codec beat value ${beat.data} does not fit in $dataWidth bits.');
      }
    }
    _validateFrame(this.input, 'input');
    _validateFrame(this.output, 'output');
  }

  static void _validateFrame(List<CodecOracleBeat> beats, String name) {
    if (beats.isEmpty) {
      throw ArgumentError('$name frame must contain at least one beat.');
    }
    if (!beats.first.start) {
      throw ArgumentError('$name frame must start with start asserted.');
    }
    if (!beats.last.last) {
      throw ArgumentError('$name frame must end with last asserted.');
    }
    for (var index = 0; index < beats.length; index++) {
      if (index != 0 && beats[index].start) {
        throw ArgumentError('$name frame may only assert start on beat zero.');
      }
      if (index != beats.length - 1 && beats[index].last) {
        throw ArgumentError(
            '$name frame may only assert last on the final beat.');
      }
    }
  }
}

/// A pure software codec oracle.
typedef CodecOracle = CodecConformanceVector Function(
  List<CodecOracleBeat> input,
);
