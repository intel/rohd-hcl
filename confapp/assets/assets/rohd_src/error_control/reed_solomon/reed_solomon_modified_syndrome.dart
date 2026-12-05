// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_modified_syndrome.dart
// Implementation of Reed Solomon Modified Syndrome.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/arithmetic/finite_field/gf_logic.dart';
import 'package:rohd_hcl/src/error_control/reed_solomon/reed_solomon_code.dart';

/// Combinational modified-syndrome generator for a fixed erasure count.
///
/// Both inputs are packed least-significant field symbol first. The leading
/// [erasureCount] products consumed by the erasure locator are omitted from
/// the output so it can feed a bounded Berlekamp--Massey implementation.
class ReedSolomonModifiedSyndrome extends Module {
  /// Packed modified syndromes.
  Logic get modifiedSyndromes => output('modifiedSyndromes');

  /// Number of known erasures represented by the locator input.
  final int erasureCount;

  /// Creates a modified-syndrome generator.
  ReedSolomonModifiedSyndrome(
    Logic syndromes,
    Logic erasureLocator, {
    required ReedSolomonCode code,
    required this.erasureCount,
    super.name = 'reed_solomon_modified_syndrome',
  }) : super(
          definitionName: 'ReedSolomonModifiedSyndrome_D${code.field.degree}_R'
              '${code.paritySymbols}_E$erasureCount',
        ) {
    final width = code.field.degree;
    if (erasureCount < 0 || erasureCount > code.paritySymbols) {
      throw ArgumentError.value(erasureCount, 'erasureCount');
    }
    final syndromeCount = code.paritySymbols;
    if (syndromes.width != syndromeCount * width) {
      throw PortWidthMismatchException(syndromes, syndromeCount * width);
    }
    if (erasureLocator.width != (erasureCount + 1) * width) {
      throw PortWidthMismatchException(
        erasureLocator,
        (erasureCount + 1) * width,
      );
    }
    final localSyndromes =
        addInput('syndromes', syndromes, width: syndromes.width);
    final localLocator = addInput(
      'erasureLocator',
      erasureLocator,
      width: erasureLocator.width,
    );
    GfLogic syndrome(int index) => GfLogic.of(
          localSyndromes.slice((index + 1) * width - 1, index * width),
          field: code.field,
        );
    GfLogic locator(int index) => GfLogic.of(
          localLocator.slice((index + 1) * width - 1, index * width),
          field: code.field,
        );

    final modified = <Logic>[];
    for (var outputIndex = 0;
        outputIndex < syndromeCount - erasureCount;
        outputIndex++) {
      final sourceIndex = outputIndex + erasureCount;
      var value = GfLogic.constant(code.field.zero);
      for (var coefficient = 0;
          coefficient <= erasureCount && coefficient <= sourceIndex;
          coefficient++) {
        value += locator(coefficient) * syndrome(sourceIndex - coefficient);
      }
      modified.add(value);
    }
    addOutput(
      'modifiedSyndromes',
      width: (syndromeCount - erasureCount) * width,
    ).gets(modified.rconcat());
  }
}
