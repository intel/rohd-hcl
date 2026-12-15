// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_forney_magnitude.dart
// Implementation of Reed Solomon Forney Magnitude.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/arithmetic/finite_field/gf_inverse.dart';
import 'package:rohd_hcl/src/arithmetic/finite_field/gf_logic.dart';
import 'package:rohd_hcl/src/arithmetic/finite_field/gf_polynomial_evaluation_matrix.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_linear_transform.dart';
import 'package:rohd_hcl/src/error_control/reed_solomon/reed_solomon_code.dart';

/// Combinational Forney error-magnitude evaluator.
///
/// Locator coefficients and syndromes are packed least-significant field
/// symbol first. Magnitudes are packed by transmitted symbol position, with
/// zero for positions not asserted in the error mask.
class ReedSolomonForneyMagnitude extends Module {
  /// Packed symbol magnitudes.
  Logic get magnitudes => output('magnitudes');

  /// Whether at least one magnitude was requested.
  Logic get valid => output('valid');

  /// Creates a fixed-capacity Forney magnitude evaluator.
  ReedSolomonForneyMagnitude(
    Logic locator,
    Logic syndromes,
    Logic errorMask, {
    required ReedSolomonCode code,
    required int correctionCapacity,
    super.name = 'reed_solomon_forney_magnitude',
  }) : super(
          definitionName: 'ReedSolomonForneyMagnitude_N${code.length}_T'
              '$correctionCapacity',
        ) {
    final width = code.field.degree;
    final locatorWidth = width * (correctionCapacity + 1);
    final syndromeWidth = width * code.paritySymbols;
    if (locator.width != locatorWidth) {
      throw PortWidthMismatchException(locator, locatorWidth);
    }
    if (syndromes.width != syndromeWidth) {
      throw PortWidthMismatchException(syndromes, syndromeWidth);
    }
    if (errorMask.width != code.length) {
      throw PortWidthMismatchException(errorMask, code.length);
    }
    final localLocator = addInput('locator', locator, width: locatorWidth);
    final localSyndromes =
        addInput('syndromes', syndromes, width: syndromeWidth);
    final localMask = addInput('errorMask', errorMask, width: code.length);
    GfLogic syndrome(int index) => GfLogic.of(
          localSyndromes.slice((index + 1) * width - 1, index * width),
          field: code.field,
        );
    GfLogic locatorCoefficient(int index) => GfLogic.of(
          localLocator.slice((index + 1) * width - 1, index * width),
          field: code.field,
        );

    final omega = <GfLogic>[
      for (var index = 0; index < code.paritySymbols; index++)
        GfLogic.constant(code.field.zero),
    ];
    for (var left = 0; left <= correctionCapacity; left++) {
      for (var right = 0;
          right < code.paritySymbols && left + right < code.paritySymbols;
          right++) {
        omega[left + right] =
            omega[left + right] + locatorCoefficient(left) * syndrome(right);
      }
    }

    final field = code.field;
    final alpha = field.x;
    final order = field.multiplicativeOrder;
    final scaleExponent = BigInt.one - BigInt.from(code.firstRoot);
    final inverseRoots = [
      for (var position = 0; position < code.length; position++)
        alpha.pow((order - BigInt.from(position)) % order),
    ];
    final evaluations = BinaryLinearTransform(
      omega.rconcat(),
      matrix: gfPolynomialEvaluationMatrix(
        points: inverseRoots,
        coefficientCount: omega.length,
        coefficientWidth: width,
        scales: [
          for (var position = 0; position < code.length; position++)
            alpha.pow((scaleExponent * BigInt.from(position)) % order),
        ],
      ),
    ).result;

    GfLogic atPosition(Logic packed, int position) => GfLogic.of(
          packed.getRange(position * width, (position + 1) * width),
          field: field,
        );
    // In characteristic two, the derivative is a polynomial in x^2 with
    // the odd locator coefficients. For degree <= 2 it is position-invariant.
    final oddCoefficients = [
      for (var index = 1; index <= correctionCapacity; index += 2)
        locatorCoefficient(index),
    ];
    final List<GfLogic> inverses;
    if (oddCoefficients.length <= 1) {
      final derivative = oddCoefficients.isEmpty
          ? GfLogic.constant(field.zero)
          : oddCoefficients.single;
      final inverse = GfInverse.typed(derivative).gfResult;
      inverses = List.filled(code.length, inverse);
    } else {
      final derivatives = BinaryLinearTransform(
        oddCoefficients.rconcat(),
        matrix: gfPolynomialEvaluationMatrix(
          points: [for (final root in inverseRoots) root.square()],
          coefficientCount: oddCoefficients.length,
          coefficientWidth: width,
        ),
      ).result;
      inverses = [
        for (var position = 0; position < code.length; position++)
          GfInverse.typed(atPosition(derivatives, position)).gfResult,
      ];
    }

    addOutput('magnitudes', width: code.length * width) <=
        [
          for (var position = 0; position < code.length; position++)
            mux(
              localMask[position],
              atPosition(evaluations, position) * inverses[position],
              Const(0, width: width),
            ),
        ].rconcat();
    addOutput('valid') <= localMask.or();
  }
}
