// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// chien_root_mask.dart
// Common fixed-point Chien root evaluation and counting hardware.
//
// 2026 December 15
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/arithmetic/finite_field/binary_extension_field.dart';
import 'package:rohd_hcl/src/arithmetic/finite_field/gf_polynomial_evaluation_matrix.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_linear_transform.dart';
import 'package:rohd_hcl/src/bit_operations/population_count/count.dart';

/// Evaluates [locator] at the inverse locations of the transmitted positions.
///
/// The returned count retains the low [countWidth] bits, matching the
/// fixed-width root counts on the public Chien-search ports.
({Logic mask, Logic count}) chienRootMask(
  Logic locator, {
  required BinaryExtensionField field,
  required int length,
  required int countWidth,
}) {
  final width = field.degree;
  final fullLength = field.multiplicativeOrder;
  final alpha = field.x;
  final evaluations = BinaryLinearTransform(
    locator,
    matrix: gfPolynomialEvaluationMatrix(
      points: [
        for (var position = 0; position < length; position++)
          alpha.pow((fullLength - BigInt.from(position)) % fullLength),
      ],
      coefficientCount: locator.width ~/ width,
      coefficientWidth: width,
    ),
  ).result;
  final mask = [
    for (var position = 0; position < length; position++)
      ~evaluations.getRange(position * width, (position + 1) * width).or(),
  ].rconcat();
  final roots = Count(mask).count;
  return (
    mask: mask,
    count: roots.width > countWidth
        ? roots.getRange(0, countWidth)
        : roots.zeroExtend(countWidth),
  );
}
