// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// minimum_and_second_minimum.dart
// Indexed minimum and second-minimum reduction.
//
// 2026 September 19
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/selection/extrema.dart';

/// Finds the minimum, second minimum, and selected minimum index.
///
/// Equal minima select the lowest input index. [secondMinimum] excludes only
/// that selected occurrence, so duplicate minima correctly produce equal first
/// and second values. Inputs are interpreted as unsigned magnitudes.
/// {@category Dataflow}
class MinimumAndSecondMinimum extends Module {
  /// Number of candidate values.
  final int count;

  /// Maximum input and output value width.
  final int valueWidth;

  /// Maximum fan-in of each comparison-tree node.
  final int radix;

  /// Lowest candidate value.
  Logic get minimum => output('minimum');

  /// Lowest value after excluding the selected [minimum] occurrence.
  Logic get secondMinimum => output('secondMinimum');

  /// Lowest-index occurrence selected for [minimum].
  Logic get minimumIndex => output('minimumIndex');

  /// Creates an indexed minimum and second-minimum reduction.
  MinimumAndSecondMinimum(
    List<Logic> values, {
    this.radix = 2,
    super.name = 'minimum_and_second_minimum',
  })  : count = values.length,
        valueWidth = _maximumWidth(values),
        super(
          definitionName: 'MinimumAndSecondMinimum_'
              'N${values.length}_'
              'W${_maximumWidth(values)}_'
              'R$radix',
        ) {
    if (count < 2) {
      throw ArgumentError.value(
        values,
        'values',
        'At least two values are required.',
      );
    }
    if (radix < 2) {
      throw ArgumentError.value(radix, 'radix', 'Must be at least two.');
    }
    final localValues = [
      for (var index = 0; index < count; index++)
        addInput(
          'value$index',
          values[index].zeroExtend(valueWidth),
          width: valueWidth,
        ),
    ];
    final first = Extrema(
      localValues,
      max: false,
      radix: radix,
      name: '${name}_first',
    );
    final maximumValue = Const(-1, width: valueWidth);
    final secondCandidates = [
      for (var index = 0; index < count; index++)
        mux(
          first.index.eq(Const(index, width: first.index.width)),
          maximumValue,
          localValues[index],
        ),
    ];
    final second = Extrema(
      secondCandidates,
      max: false,
      radix: radix,
      name: '${name}_second',
    );

    addOutput('minimum', width: valueWidth) <= first.val;
    addOutput('secondMinimum', width: valueWidth) <= second.val;
    addOutput(
          'minimumIndex',
          width: max(1, count.log2Ceil),
        ) <=
        first.index;
  }
}

int _maximumWidth(List<Logic> values) =>
    values.isEmpty ? 0 : values.map((value) => value.width).reduce(max);
