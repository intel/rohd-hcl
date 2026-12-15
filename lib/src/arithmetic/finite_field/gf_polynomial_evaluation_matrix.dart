// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// gf_polynomial_evaluation_matrix.dart
// Elaboration-time binary matrices for evaluating field polynomials.
//
// 2026 December 15
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/src/arithmetic/finite_field/gf_value.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_matrix.dart';

/// Builds the binary transform for evaluating a packed polynomial at [points].
///
/// The coefficients are packed constant-term first and each has
/// [coefficientWidth] polynomial-basis bits. Results are packed in point
/// order, with the first point in the least-significant field element. When
/// supplied, [scales] multiply the corresponding evaluations.
BinaryMatrix gfPolynomialEvaluationMatrix({
  required List<GfValue> points,
  required int coefficientCount,
  required int coefficientWidth,
  List<GfValue>? scales,
}) {
  if (points.isEmpty) {
    throw ArgumentError.value(
      points,
      'points',
      'At least one point is needed.',
    );
  }
  final field = points.first.field;
  if (coefficientCount < 1) {
    throw ArgumentError.value(coefficientCount, 'coefficientCount');
  }
  if (coefficientWidth < 1 || coefficientWidth > field.degree) {
    throw ArgumentError.value(coefficientWidth, 'coefficientWidth');
  }
  if (scales != null && scales.length != points.length) {
    throw ArgumentError.value(
      scales,
      'scales',
      'Expected one scale per point.',
    );
  }

  final basis = [
    for (var bit = 0; bit < coefficientWidth; bit++)
      field.element(BigInt.one << bit),
  ];
  final rows = <BigInt>[];
  for (final (index, point) in points.indexed) {
    field.requireCompatible(point.field);
    final evaluation = List.filled(field.degree, BigInt.zero);
    var power = scales?[index] ?? field.one;
    field.requireCompatible(power.field);
    for (var coefficient = 0; coefficient < coefficientCount; coefficient++) {
      for (final (bit, element) in basis.indexed) {
        final value = (element * power).value;
        final columnMask = BigInt.one << (coefficient * coefficientWidth + bit);
        for (var row = 0; row < field.degree; row++) {
          if (((value >> row) & BigInt.one) != BigInt.zero) {
            evaluation[row] |= columnMask;
          }
        }
      }
      power *= point;
    }
    rows.addAll(evaluation);
  }
  return BinaryMatrix(rows, columnCount: coefficientCount * coefficientWidth);
}
