// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// lane_reliability.dart
// Implementation of Lane Reliability.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/bit_operations/population_count/count.dart';
import 'package:rohd_hcl/src/exceptions.dart';

/// Aggregates per-lane error-correction metadata into policy signals.
///
/// The masks use one bit per lane. Count outputs report the number of set
/// lanes, while aggregate outputs support common poison, retry, and commit
/// policies without duplicating reduction logic.
class LaneReliabilitySummary extends Module {
  /// Whether any lane reported an error.
  Logic get anyError => output('anyError');

  /// Whether any lane is uncorrectable.
  Logic get anyUncorrectable => output('anyUncorrectable');

  /// Whether all detected errors were corrected.
  Logic get allDetectedCorrected => output('allDetectedCorrected');

  /// Number of lanes that reported an error.
  Logic get errorCount => output('errorCount');

  /// Number of lanes that were corrected.
  Logic get correctedCount => output('correctedCount');

  /// Number of lanes that were uncorrectable.
  Logic get uncorrectableCount => output('uncorrectableCount');

  /// Creates a lane reliability summary.
  LaneReliabilitySummary({
    required Logic errorDetectedMask,
    required Logic correctedMask,
    required Logic uncorrectableMask,
    super.name = 'lane_reliability_summary',
  }) : super(
          definitionName: 'LaneReliabilitySummary_L${errorDetectedMask.width}',
        ) {
    if (errorDetectedMask.width != correctedMask.width ||
        errorDetectedMask.width != uncorrectableMask.width) {
      throw RohdHclException('Lane reliability masks must have equal widths.');
    }
    final detected = addInput(
      'errorDetectedMask',
      errorDetectedMask,
      width: errorDetectedMask.width,
    );
    final corrected = addInput(
      'correctedMask',
      correctedMask,
      width: correctedMask.width,
    );
    final uncorrectable = addInput(
      'uncorrectableMask',
      uncorrectableMask,
      width: uncorrectableMask.width,
    );
    final errorCountValue = Count(detected).count;
    final correctedCountValue = Count(corrected).count;
    final uncorrectableCountValue = Count(uncorrectable).count;

    addOutput('anyError') <= detected.or();
    addOutput('anyUncorrectable') <= uncorrectable.or();
    addOutput('allDetectedCorrected') <= detected.or() & ~uncorrectable.or();
    addOutput('errorCount', width: errorCountValue.width) <= errorCountValue;
    addOutput('correctedCount', width: correctedCountValue.width) <=
        correctedCountValue;
    addOutput('uncorrectableCount', width: uncorrectableCountValue.width) <=
        uncorrectableCountValue;
  }
}
