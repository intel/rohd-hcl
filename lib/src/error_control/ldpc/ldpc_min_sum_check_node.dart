// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ldpc_min_sum_check_node.dart
// Reusable quantized LDPC min-sum check-node arithmetic.
//
// 2026 September 18
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/arithmetic/conversion/numeric_narrowing.dart';
import 'package:rohd_hcl/src/bit_operations/population_count/count.dart';
import 'package:rohd_hcl/src/dataflow/reduction/reduction_tree_generator.dart';
import 'package:rohd_hcl/src/dataflow/selection/minimum_and_second_minimum.dart';

/// Computes all outgoing messages for one quantized min-sum check node.
///
/// The optional active mask permits a shared engine to serve checks with
/// different
/// degrees. Inactive inputs do not contribute to sign or minimum reductions,
/// and their outputs are zero. At least two inputs must be active for a valid
/// check-node operation.
/// {@category Error Control}
class LdpcMinSumCheckNode extends Module {
  /// Number of physical input and output slots.
  final int inputCount;

  /// Width of each signed two's-complement message.
  final int llrWidth;

  /// Numerator of the check-magnitude normalization factor.
  final int normalizationNumerator;

  /// Power-of-two denominator shift of the normalization factor.
  final int normalizationShift;

  /// Non-negative offset subtracted from normalized magnitudes.
  final int offset;

  /// Outgoing check-to-variable messages in input order.
  late final List<Logic> messages;

  /// High when fewer than two input slots are active.
  Logic get invalidActiveCount => output('invalidActiveCount');

  /// Creates one min-sum check-node engine.
  LdpcMinSumCheckNode(
    List<Logic> variableMessages, {
    Logic? activeMask,
    this.normalizationNumerator = 1,
    this.normalizationShift = 0,
    this.offset = 0,
    super.name = 'ldpc_min_sum_check_node',
  })  : inputCount = variableMessages.length,
        llrWidth = variableMessages.isEmpty ? 0 : variableMessages.first.width,
        super(
          definitionName: 'LdpcMinSumCheckNode_N${variableMessages.length}_'
              'Q${variableMessages.isEmpty ? 0 : variableMessages.first.width}_'
              'A${normalizationNumerator}S${normalizationShift}_O$offset',
        ) {
    if (inputCount < 2) {
      throw ArgumentError.value(
        variableMessages,
        'variableMessages',
        'At least two messages are required.',
      );
    }
    if (llrWidth < 3 ||
        variableMessages.any((message) => message.width != llrWidth)) {
      throw ArgumentError(
        'Every min-sum message must have the same width of at least three.',
      );
    }
    if (activeMask != null && activeMask.width != inputCount) {
      throw PortWidthMismatchException(activeMask, inputCount);
    }
    validateLdpcMinSumConfiguration(
      llrWidth: llrWidth,
      maxIterations: 1,
      normalizationNumerator: normalizationNumerator,
      normalizationShift: normalizationShift,
      offset: offset,
    );

    final localMessages = [
      for (var index = 0; index < inputCount; index++)
        addInput(
          'variableMessage$index',
          variableMessages[index],
          width: llrWidth,
        ),
    ];
    final localActive = activeMask == null
        ? Const(-1, width: inputCount)
        : addInput('activeMask', activeMask, width: inputCount);
    final activeCount = Count(
      localActive,
      name: '${name}_active_count',
    ).count;
    addOutput('invalidActiveCount') <= activeCount.lt(2);

    final totalSign = [
      for (var index = 0; index < inputCount; index++)
        localMessages[index][-1] & localActive[index],
    ].reduce((left, right) => left ^ right);
    final maximumMagnitude = Const(-1, width: llrWidth);
    final magnitudes = [
      for (var index = 0; index < inputCount; index++)
        mux(
          localActive[index],
          ldpcAbsoluteMagnitude(
            localMessages[index],
            '${name}_magnitude_$index',
          ),
          maximumMagnitude,
        ),
    ];
    final minima = MinimumAndSecondMinimum(
      magnitudes,
      name: '${name}_minima',
    );
    messages = [
      for (var index = 0; index < inputCount; index++)
        addOutput('message$index', width: llrWidth),
    ];
    for (var index = 0; index < inputCount; index++) {
      final extrinsicMinimum = mux(
        minima.minimumIndex.eq(
          Const(index, width: minima.minimumIndex.width),
        ),
        minima.secondMinimum,
        minima.minimum,
      );
      final adjusted = adjustLdpcCheckMagnitude(
        extrinsicMinimum,
        normalizationNumerator: normalizationNumerator,
        normalizationShift: normalizationShift,
        offset: offset,
        name: '${name}_adjusted_$index',
      );
      messages[index] <=
          mux(
            localActive[index],
            applyLdpcMessageSign(
              adjusted,
              totalSign ^ localMessages[index][-1],
              '${name}_signed_$index',
            ),
            Const(0, width: llrWidth),
          );
    }
  }
}

/// Returns the unsigned magnitude of a two's-complement LDPC message.
Logic ldpcAbsoluteMagnitude(Logic value, String name) {
  final negated =
      ((~value) + Const(1, width: value.width)).getRange(0, value.width);
  return mux(value[-1], negated, value).named(name);
}

/// Applies normalized and offset min-sum magnitude adjustment.
Logic adjustLdpcCheckMagnitude(
  Logic minimum, {
  required int normalizationNumerator,
  required int normalizationShift,
  required int offset,
  required String name,
}) {
  var normalized = minimum;
  if (normalizationNumerator != 1 || normalizationShift != 0) {
    final numeratorWidth = normalizationNumerator.bitLength > 0
        ? normalizationNumerator.bitLength
        : 1;
    final productWidth = minimum.width + numeratorWidth;
    final product = minimum.zeroExtend(productWidth) *
        Const(normalizationNumerator, width: productWidth);
    normalized = (product >> normalizationShift).getRange(0, minimum.width);
  }
  if (offset == 0) {
    return normalized.named(name);
  }
  return mux(
    normalized.gt(Const(offset, width: minimum.width)),
    normalized - Const(offset, width: minimum.width),
    Const(0, width: minimum.width),
  ).named(name);
}

/// Applies [sign] to an unsigned LDPC message magnitude.
Logic applyLdpcMessageSign(Logic magnitude, Logic sign, String name) {
  final maximumPositive = Const(
    (BigInt.one << (magnitude.width - 1)) - BigInt.one,
    width: magnitude.width,
  );
  final positiveMagnitude =
      mux(magnitude.gt(maximumPositive), maximumPositive, magnitude);
  final negative = ((~magnitude) + Const(1, width: magnitude.width))
      .getRange(0, magnitude.width);
  return mux(sign, negative, positiveMagnitude).named(name);
}

/// Validates quantized min-sum configuration shared by software and hardware.
void validateLdpcMinSumConfiguration({
  required int llrWidth,
  required int maxIterations,
  required int normalizationNumerator,
  required int normalizationShift,
  required int offset,
}) {
  if (llrWidth < 3) {
    throw ArgumentError.value(
      llrWidth,
      'llrWidth',
      'Must be at least three.',
    );
  }
  if (maxIterations < 1) {
    throw ArgumentError.value(
      maxIterations,
      'maxIterations',
      'Must be positive.',
    );
  }
  if (normalizationShift < 0 ||
      normalizationNumerator < 1 ||
      normalizationNumerator > (1 << normalizationShift)) {
    throw ArgumentError(
      'The normalization factor must be in (0, 1] and represented as '
      'normalizationNumerator / 2^normalizationShift.',
    );
  }
  if (offset < 0 || offset >= (1 << (llrWidth - 1))) {
    throw ArgumentError.value(
      offset,
      'offset',
      'Must fit in the non-negative LLR magnitude range.',
    );
  }
}

/// Adds signed LDPC messages and saturates to [width].
Logic saturatingLdpcSignedSum(
  List<Logic> values, {
  required int width,
  required String name,
}) {
  if (values.isEmpty) {
    throw ArgumentError.value(values, 'values', 'Must not be empty.');
  }
  final calculationWidth = width + _maximum(1, values.length.log2Ceil);
  final extended = [
    for (final value in values) value.signExtend(calculationWidth),
  ];
  final sum = extended.length == 1
      ? extended.single
      : ReductionTreeGenerator(
          extended,
          (inputs, {depth = 0, control, name = 'sum'}) => inputs.reduce(
            (left, right) => (left + right).getRange(0, calculationWidth),
          ),
        ).out;
  return NumericNarrowing(
    sum,
    outputWidth: width,
    signed: true,
    overflowMode: NumericOverflowMode.saturate,
    name: '${name}_saturate',
  ).result.named(name);
}

/// Subtracts signed [subtrahend] from [minuend] and saturates to [width].
Logic saturatingLdpcSignedDifference(
  Logic minuend,
  Logic subtrahend, {
  required int width,
  required String name,
}) {
  final calculationWidth = width + 1;
  final difference = (minuend.signExtend(calculationWidth) -
          subtrahend.signExtend(calculationWidth))
      .getRange(0, calculationWidth);
  return NumericNarrowing(
    difference,
    outputWidth: width,
    signed: true,
    overflowMode: NumericOverflowMode.saturate,
    name: '${name}_saturate',
  ).result.named(name);
}

int _maximum(int left, int right) => left > right ? left : right;
