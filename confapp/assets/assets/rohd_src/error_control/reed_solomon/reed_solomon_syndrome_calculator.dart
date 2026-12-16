// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_syndrome_calculator.dart
// Implementation of Reed Solomon Syndrome Calculator.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/arithmetic/finite_field/gf_polynomial_evaluation_matrix.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_linear_transform.dart';
import 'package:rohd_hcl/src/error_control/reed_solomon/reed_solomon_code.dart';

/// Combinational calculator for consecutive Reed--Solomon syndromes.
///
/// Input and output symbols are packed with symbol zero in the
/// least-significant field-sized slice. Syndrome zero corresponds to
/// `firstRoot`.
class ReedSolomonSyndromeCalculator extends Module {
  /// Packed consecutive syndromes.
  Logic get syndromes => output('syndromes');

  /// Creates a packed Reed--Solomon syndrome calculator.
  ReedSolomonSyndromeCalculator(
    Logic received, {
    required ReedSolomonCode code,
    super.name = 'reed_solomon_syndrome_calculator',
  }) : super(
          definitionName: 'ReedSolomonSyndromeCalculator_N${code.length}_K'
              '${code.messageSymbols}_R${code.firstRoot}',
        ) {
    final symbolWidth = code.field.degree;
    if (received.width != code.length * symbolWidth) {
      throw PortWidthMismatchException(
        received,
        code.length * symbolWidth,
      );
    }
    final localReceived = addInput(
      'received',
      received,
      width: received.width,
    );
    final evaluation = BinaryLinearTransform(
      localReceived,
      matrix: gfPolynomialEvaluationMatrix(
        points: [
          for (var index = 0; index < code.paritySymbols; index++)
            code.field.x.pow(
              BigInt.from((code.firstRoot + index) % code.fullLength),
            ),
        ],
        coefficientCount: code.length,
        coefficientWidth: symbolWidth,
      ),
    );
    addOutput('syndromes', width: symbolWidth * code.paritySymbols) <=
        evaluation.result;
  }
}
