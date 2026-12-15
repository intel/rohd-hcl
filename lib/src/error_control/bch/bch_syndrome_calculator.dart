// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_syndrome_calculator.dart
// Implementation of Bch Syndrome Calculator.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/arithmetic/finite_field/gf_polynomial_evaluation_matrix.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_linear_transform.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_code.dart';

/// Combinational calculator for consecutive BCH syndromes.
///
/// Syndromes are packed with syndrome zero in the least-significant field
/// element, followed by increasing root exponents.
class BchSyndromeCalculator extends Module {
  /// Packed consecutive syndromes.
  Logic get syndromes => output('syndromes');

  /// Width of each field-valued syndrome.
  final int syndromeWidth;

  /// Number of consecutive syndromes.
  final int syndromeCount;

  /// Creates a BCH syndrome calculator.
  BchSyndromeCalculator(
    Logic codeword, {
    required BchCode code,
    super.name = 'bch_syndrome_calculator',
  })  : syndromeWidth = code.field.degree,
        syndromeCount = code.designedDistance - 1,
        super(
          definitionName:
              'BchSyndromeCalculator_N${code.length}_D${code.designedDistance}',
        ) {
    if (codeword.width != code.length) {
      throw PortWidthMismatchException(codeword, code.length);
    }
    final localCodeword = addInput('codeword', codeword, width: code.length);
    final evaluation = BinaryLinearTransform(
      localCodeword,
      matrix: gfPolynomialEvaluationMatrix(
        points: [
          for (var index = 0; index < syndromeCount; index++)
            code.field.x.pow(
              BigInt.from((code.firstRoot + index) % code.fullLength),
            ),
        ],
        coefficientCount: code.length,
        coefficientWidth: 1,
      ),
    );
    addOutput('syndromes', width: syndromeWidth * syndromeCount) <=
        evaluation.result;
  }
}
