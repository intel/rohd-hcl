// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_two_error_locator.dart
// Implementation of Bch Two Error Locator.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/arithmetic/finite_field/gf_inverse.dart';
import 'package:rohd_hcl/src/arithmetic/finite_field/gf_logic.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_code.dart';

/// Combinational BCH locator for exactly two detected errors.
///
/// The module solves the two-error key equations from four consecutive
/// syndromes. It is a deliberately bounded stage: clean and one-error patterns
/// are reported as invalid, while a general Berlekamp--Massey architecture
/// remains a separate future component.
class BchTwoErrorLocator extends Module {
  /// Packed locator coefficients `[1, sigma1, sigma2]`.
  Logic get locator => output('locator');

  /// Locator degree, one of zero or two for this bounded architecture.
  Logic get locatorDegree => output('locatorDegree');

  /// Whether a non-degenerate two-error locator was generated.
  Logic get valid => output('valid');

  /// Creates a two-error locator from four packed syndromes.
  BchTwoErrorLocator(
    Logic syndromes, {
    required BchCode code,
    super.name = 'bch_two_error_locator',
  }) : super(
          definitionName: 'BchTwoErrorLocator_D${code.field.degree}',
        ) {
    if (code.designedDistance < 5) {
      throw ArgumentError('Two-error BCH location requires distance >= 5.');
    }
    final width = code.field.degree;
    if (syndromes.width != width * 4) {
      throw PortWidthMismatchException(syndromes, width * 4);
    }
    final localSyndromes =
        addInput('syndromes', syndromes, width: syndromes.width);
    GfLogic syndrome(int index) => GfLogic.of(
          localSyndromes.slice((index + 1) * width - 1, index * width),
          field: code.field,
        );

    final s1 = syndrome(0);
    final s2 = syndrome(1);
    final s3 = syndrome(2);
    final s4 = syndrome(3);
    final denominator = (s1 * s3) + (s2 * s2);
    final numeratorOne = (s1 * s4) + (s2 * s3);
    final numeratorTwo = (s2 * s4) + (s3 * s3);
    final inverse = GfInverse.typed(denominator);
    final sigmaOne = numeratorOne * inverse.gfResult;
    final sigmaTwo = numeratorTwo * inverse.gfResult;
    final nonzero = denominator.neq(GfLogic.constant(code.field.zero));
    final packedLocator = Const(1, width: width * 3) |
        (sigmaOne.zeroExtend(width * 3) << width) |
        (sigmaTwo.zeroExtend(width * 3) << (2 * width));

    addOutput('locator', width: width * 3) <=
        mux(nonzero, packedLocator, Const(0, width: width * 3));
    addOutput('locatorDegree', width: 3) <=
        mux(
          nonzero,
          Logic.from(Const(2, width: 3)),
          Logic.from(Const(0, width: 3)),
        );
    addOutput('valid') <= nonzero;
  }
}
