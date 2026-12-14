// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_chien_search.dart
// Implementation of Reed Solomon Chien Search.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/arithmetic/finite_field/gf_logic.dart';
import 'package:rohd_hcl/src/error_control/reed_solomon/reed_solomon_code.dart';

/// Combinational Chien search for a Reed--Solomon locator polynomial.
///
/// Locator coefficients are packed constant-term first. A zero at
/// `alpha^-position` sets the corresponding symbol bit in [errorMask].
class ReedSolomonChienSearch extends Module {
  /// Mask of located erroneous symbol positions.
  Logic get errorMask => output('errorMask');

  /// Number of roots found during the search.
  Logic get errorCount => output('errorCount');

  /// Whether the root count matches the supplied locator degree.
  Logic get valid => output('valid');

  /// Whether the locator degree is zero or its roots do not match.
  Logic get uncorrectable => output('uncorrectable');

  /// Creates a fixed-capacity Reed--Solomon Chien search.
  ReedSolomonChienSearch(
    Logic locator,
    Logic locatorDegree, {
    required ReedSolomonCode code,
    required int correctionCapacity,
    super.name = 'reed_solomon_chien_search',
  }) : super(
          definitionName:
              'ReedSolomonChienSearch_N${code.length}_T$correctionCapacity',
        ) {
    if (correctionCapacity < 1) {
      throw ArgumentError.value(correctionCapacity, 'correctionCapacity');
    }
    final width = code.field.degree;
    final locatorWidth = width * (correctionCapacity + 1);
    if (locator.width != locatorWidth) {
      throw PortWidthMismatchException(locator, locatorWidth);
    }
    if (locatorDegree.width < (correctionCapacity + 1).bitLength) {
      throw PortWidthMismatchException(
        locatorDegree,
        (correctionCapacity + 1).bitLength,
      );
    }
    final localLocator = addInput('locator', locator, width: locatorWidth);
    final localDegree = addInput(
      'locatorDegree',
      locatorDegree,
      width: locatorDegree.width,
    );
    Logic mask = Const(0, width: code.length);
    Logic count = Const(0, width: locatorDegree.width);

    for (var position = 0; position < code.length; position++) {
      final inverseRoot = GfLogic.constant(
        code.field.x.pow(
          BigInt.from((code.fullLength - position) % code.fullLength),
        ),
      );
      var value = GfLogic.of(
        localLocator.slice(
          correctionCapacity * width + width - 1,
          correctionCapacity * width,
        ),
        field: code.field,
      );
      for (var coefficient = correctionCapacity - 1;
          coefficient >= 0;
          coefficient--) {
        final coefficientValue = GfLogic.of(
          localLocator.slice(
            coefficient * width + width - 1,
            coefficient * width,
          ),
          field: code.field,
        );
        value = value * inverseRoot + coefficientValue;
      }
      final isRoot = value.eq(GfLogic.constant(code.field.zero));
      mask = mask |
          mux(
            isRoot,
            Logic.from(Const(BigInt.one << position, width: code.length)),
            Logic.from(Const(0, width: code.length)),
          );
      count = mux(
        isRoot,
        count + Const(1, width: count.width),
        count,
      );
    }

    addOutput('errorMask', width: code.length) <= mask;
    addOutput('errorCount', width: count.width) <= count;
    final rootsMatch = count.eq(localDegree);
    addOutput('valid') <= rootsMatch & localDegree.neq(0);
    addOutput('uncorrectable') <= ~rootsMatch | localDegree.eq(0);
  }
}
