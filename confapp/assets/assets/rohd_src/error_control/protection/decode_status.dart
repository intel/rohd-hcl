// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// decode_status.dart
// Typed status contracts for block and iterative error-correction decoders.
//
// 2026 October 9
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/exceptions.dart';

/// The result status of one combinational or completed block decode.
///
/// [errorDetected] is high for every error reported by the decoder.
/// [corrected] means the decoder produced [data] within its guaranteed
/// correction capability. [uncorrectable] means an error was detected but
/// valid correction is not guaranteed. [corrected] and [uncorrectable] must not
/// both be high. [errorDetected] is equivalent to their OR. [correctionCount]
/// is zero unless [corrected] is high.
///
/// A decoder without a code-specific syndrome uses a one-bit [syndrome] tied
/// low. Status is meaningful in the same transaction as [data].
/// {@category Error Control}
class BlockDecodeStatus<T extends Logic> extends LogicStructure {
  /// Decoded data, corrected when [corrected] is high.
  T get data => elements[0] as T;

  /// Code-specific syndrome or residual check value.
  Logic get syndrome => elements[1];

  /// High when the decoder detected any error.
  Logic get errorDetected => elements[2];

  /// High when the decoder corrected [data].
  Logic get corrected => elements[3];

  /// High when detected corruption could not be reliably corrected.
  Logic get uncorrectable => elements[4];

  /// Number of corrected symbols or bits.
  Logic get correctionCount => elements[5];

  /// Width of [syndrome].
  final int syndromeWidth;

  /// Width of [correctionCount].
  final int correctionCountWidth;

  /// Creates a block decode status carrying [data].
  BlockDecodeStatus(
    T data, {
    required this.syndromeWidth,
    required this.correctionCountWidth,
    String? name,
  }) : super(
          [
            data,
            Logic(
              name: 'syndrome',
              width: _validatedWidth(syndromeWidth, 'syndromeWidth'),
            ),
            Logic(name: 'errorDetected'),
            Logic(name: 'corrected'),
            Logic(name: 'uncorrectable'),
            Logic(
              name: 'correctionCount',
              width: _validatedWidth(
                correctionCountWidth,
                'correctionCountWidth',
              ),
            ),
          ],
          name: name ?? '${data.name}_decode_status',
        );

  @override
  BlockDecodeStatus<T> clone({String? name}) => BlockDecodeStatus<T>(
        data.cloneTyped(),
        syndromeWidth: syndromeWidth,
        correctionCountWidth: correctionCountWidth,
        name: name ?? this.name,
      );
}

/// Completion status for one framed iterative decode transaction.
///
/// This structure is intended to accompany a valid framed result.
/// [converged] means all code constraints were satisfied. [decodeFailure] means
/// a valid frame was processed but decoding terminated without a valid
/// codeword. [frameError] reports a malformed, truncated, or otherwise invalid
/// frame that could not be decoded. Exactly one of [converged],
/// [decodeFailure], and [frameError] is high with each valid completion.
/// [iterationsUsed] is the number of iterations actually executed and may be
/// zero for an immediate convergence or framing failure.
/// {@category Error Control}
class IterativeDecodeStatus extends LogicStructure {
  /// High when the decoder satisfied its convergence criteria.
  Logic get converged => elements[0];

  /// High when decoding terminated without a valid codeword.
  Logic get decodeFailure => elements[1];

  /// Number of decoding iterations actually executed.
  Logic get iterationsUsed => elements[2];

  /// High when the input frame or framing protocol was invalid.
  Logic get frameError => elements[3];

  /// Width of [iterationsUsed].
  final int iterationCountWidth;

  /// Creates an iterative decoder completion status.
  IterativeDecodeStatus({
    required this.iterationCountWidth,
    String name = 'iterative_decode_status',
  }) : super(
          [
            Logic(name: 'converged'),
            Logic(name: 'decodeFailure'),
            Logic(
              name: 'iterationsUsed',
              width: _validatedWidth(
                iterationCountWidth,
                'iterationCountWidth',
              ),
            ),
            Logic(name: 'frameError'),
          ],
          name: name,
        );

  IterativeDecodeStatus._clone(
    LogicStructure original, {
    required this.iterationCountWidth,
    String? name,
  }) : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name ?? original.name,
        );

  @override
  IterativeDecodeStatus clone({String? name}) => IterativeDecodeStatus._clone(
        this,
        iterationCountWidth: iterationCountWidth,
        name: name,
      );
}

int _validatedWidth(int width, String name) {
  if (width <= 0) {
    throw RohdHclException('$name must be greater than zero.');
  }
  return width;
}
