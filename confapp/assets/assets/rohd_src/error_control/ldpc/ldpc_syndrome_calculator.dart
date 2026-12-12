// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ldpc_syndrome_calculator.dart
// LDPC parity-check syndrome hardware.
//
// 2026 September 19
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_linear_transform.dart';
import 'package:rohd_hcl/src/bit_operations/population_count/count.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';

/// Computes the binary syndrome for an LDPC codeword.
/// {@category Error Control}
class LdpcSyndromeCalculator extends Module {
  /// Code descriptor used by this calculator.
  final LdpcCode code;

  /// One bit per unsatisfied parity check.
  Logic get syndrome => output('syndrome');

  /// High when every parity check is satisfied.
  Logic get validCodeword => output('validCodeword');

  /// Number of unsatisfied parity checks.
  Logic get unsatisfiedCheckCount => output('unsatisfiedCheckCount');

  /// Creates a combinational parity-check calculator.
  LdpcSyndromeCalculator(
    Logic codeword, {
    required this.code,
    super.name = 'ldpc_syndrome_calculator',
  }) : super(
          definitionName:
              'LdpcSyndromeCalculator_N${code.length}_M${code.parityBits}_'
              '${code.parityCheckMatrix.configurationSignature}',
        ) {
    if (codeword.width != code.length) {
      throw PortWidthMismatchException(codeword, code.length);
    }
    final localCodeword = addInput('codeword', codeword, width: code.length);
    final checked = BinaryLinearTransform(
      localCodeword,
      matrix: code.parityCheckMatrix,
      name: '${name}_checks',
    );
    final count = Count(checked.result, name: '${name}_unsatisfied_count');
    addOutput('syndrome', width: code.parityBits) <= checked.result;
    addOutput('validCodeword') <= ~checked.result.or();
    addOutput('unsatisfiedCheckCount', width: count.count.width) <= count.count;
  }
}
