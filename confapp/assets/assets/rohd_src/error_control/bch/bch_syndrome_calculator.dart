// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_syndrome_calculator.dart
// Implementation of Bch Syndrome Calculator.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/arithmetic/finite_field/gf_logic.dart';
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
    final results = <Logic>[];
    for (var root = code.firstRoot;
        root < code.firstRoot + code.designedDistance - 1;
        root++) {
      final point = GfLogic.constant(
        code.field.x.pow(BigInt.from(root % code.fullLength)),
      );
      var value = GfLogic.constant(code.field.zero);
      for (var index = code.fullLength - 1; index >= 0; index--) {
        final coefficient = GfLogic.of(
          index < code.length
              ? mux(
                  localCodeword[index],
                  Logic.from(Const(1, width: code.field.degree)),
                  Logic.from(Const(0, width: code.field.degree)),
                )
              : Const(0, width: code.field.degree),
          field: code.field,
        );
        value = (value * point) + coefficient;
      }
      results.add(value);
    }
    addOutput('syndromes', width: syndromeWidth * syndromeCount) <=
        results.rconcat();
  }
}
