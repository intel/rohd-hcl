// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_combined_locator.dart
// Implementation of Reed Solomon Combined Locator.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/arithmetic/finite_field/gf_logic.dart';
import 'package:rohd_hcl/src/error_control/reed_solomon/reed_solomon_code.dart';

/// Multiplies packed Reed--Solomon erasure and unknown-error locators.
///
/// Coefficients are packed least-significant field symbol first. Both input
/// locators are monic polynomials with constant terms at coefficient zero.
class ReedSolomonCombinedLocator extends Module {
  /// Packed combined locator coefficients.
  Logic get locator => output('locator');

  /// Creates a combinational locator multiplication stage.
  ReedSolomonCombinedLocator(
    Logic erasureLocator,
    Logic errorLocator, {
    required ReedSolomonCode code,
    required int erasureCount,
    required int errorCapacity,
    super.name = 'reed_solomon_combined_locator',
  }) : super(
          definitionName:
              'ReedSolomonCombinedLocator_N${code.length}_E$erasureCount'
              '_T$errorCapacity',
        ) {
    if (erasureCount < 0 || errorCapacity < 0) {
      throw ArgumentError('Locator degrees cannot be negative.');
    }
    final width = code.field.degree;
    final erasureWidth = (erasureCount + 1) * width;
    final errorWidth = (errorCapacity + 1) * width;
    if (erasureLocator.width != erasureWidth) {
      throw PortWidthMismatchException(erasureLocator, erasureWidth);
    }
    if (errorLocator.width != errorWidth) {
      throw PortWidthMismatchException(errorLocator, errorWidth);
    }
    final localErasure =
        addInput('erasureLocator', erasureLocator, width: erasureWidth);
    final localError =
        addInput('errorLocator', errorLocator, width: errorWidth);

    GfLogic erasureCoefficient(int index) => GfLogic.of(
          localErasure.slice((index + 1) * width - 1, index * width),
          field: code.field,
        );
    GfLogic errorCoefficient(int index) => GfLogic.of(
          localError.slice((index + 1) * width - 1, index * width),
          field: code.field,
        );

    final coefficients = <GfLogic>[];
    for (var index = 0; index <= erasureCount + errorCapacity; index++) {
      var value = GfLogic.constant(code.field.zero);
      for (var erasureIndex = 0; erasureIndex <= erasureCount; erasureIndex++) {
        final errorIndex = index - erasureIndex;
        if (errorIndex >= 0 && errorIndex <= errorCapacity) {
          value +=
              erasureCoefficient(erasureIndex) * errorCoefficient(errorIndex);
        }
      }
      coefficients.add(value);
    }

    addOutput(
      'locator',
      width: (erasureCount + errorCapacity + 1) * width,
    ).gets(coefficients.rconcat());
  }
}
