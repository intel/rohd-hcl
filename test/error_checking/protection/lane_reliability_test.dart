// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// lane_reliability_test.dart
// Tests for Lane Reliability.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('summarizes lane correction and failure masks', () async {
    final summary = LaneReliabilitySummary(
      errorDetectedMask: Logic(width: 4),
      correctedMask: Logic(width: 4),
      uncorrectableMask: Logic(width: 4),
    );
    await summary.build();
    final detected = summary.input('errorDetectedMask');
    final corrected = summary.input('correctedMask');
    final uncorrectable = summary.input('uncorrectableMask');
    detected.inject(11);
    corrected.inject(3);
    uncorrectable.inject(8);
    await Simulator.tick();

    expect(summary.anyError.value.toInt(), equals(1));
    expect(summary.anyUncorrectable.value.toInt(), equals(1));
    expect(summary.allDetectedCorrected.value.toInt(), equals(0));
    expect(summary.errorCount.value.toInt(), equals(3));
    expect(summary.correctedCount.value.toInt(), equals(2));
    expect(summary.uncorrectableCount.value.toInt(), equals(1));
  });

  test('rejects masks with mismatched lane counts', () {
    expect(
      () => LaneReliabilitySummary(
        errorDetectedMask: Logic(width: 2),
        correctedMask: Logic(width: 3),
        uncorrectableMask: Logic(width: 2),
      ),
      throwsA(isA<RohdHclException>()),
    );
  });
}
