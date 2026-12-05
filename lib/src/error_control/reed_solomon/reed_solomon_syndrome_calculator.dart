// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_syndrome_calculator.dart
// Implementation of Reed Solomon Syndrome Calculator.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/arithmetic/finite_field/gf_logic.dart';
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
    final results = <Logic>[];
    for (var syndrome = 0; syndrome < code.paritySymbols; syndrome++) {
      final point = GfLogic.constant(
        code.field.x.pow(
          BigInt.from((code.firstRoot + syndrome) % code.fullLength),
        ),
      );
      var value = GfLogic.constant(code.field.zero);
      for (var index = code.length - 1; index >= 0; index--) {
        final symbol = GfLogic.of(
          localReceived.slice(
            (index + 1) * symbolWidth - 1,
            index * symbolWidth,
          ),
          field: code.field,
        );
        value = value * point + symbol;
      }
      results.add(value);
    }
    addOutput('syndromes', width: symbolWidth * code.paritySymbols) <=
        results.rconcat();
  }
}
