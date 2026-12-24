// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// stored_value_test.dart
// Tests four-state equality of stored values against a per-bit reference.
//
// 2026 December 23
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/memory/state/stored_value.dart';
import 'package:test/test.dart';

/// Combines the four-state equality of each bit pair with a four-state AND.
LogicValue _perBitEqual(LogicValue left, LogicValue right) {
  var result = LogicValue.one;
  for (var bit = 0; bit < left.width; bit++) {
    result &= left[bit].eq(right[bit]);
  }
  return result;
}

void main() {
  // Random four-state pairs, mostly equal or nearly equal so that X/Z bits
  // decide the result as often as a definite mismatch does.
  test('stored equality matches a per-bit four-state comparison', () {
    final random = Random(5);
    LogicValue randomBit() => const [
          LogicValue.zero,
          LogicValue.one,
          LogicValue.x,
          LogicValue.z,
        ][random.nextInt(4)];

    for (final width in [0, 1, 2, 7, 64, 65, 130]) {
      final left = Logic(width: width);
      final right = Logic(width: width);
      final equal = storedLogicValuesEqual(left, right);
      for (var trial = 0; trial < 200; trial++) {
        final leftValue =
            LogicValue.ofIterable(List.generate(width, (_) => randomBit()));
        var rightValue = leftValue;
        for (var change = random.nextInt(3);
            change > 0 && width > 0;
            change--) {
          rightValue = rightValue.withSet(random.nextInt(width), randomBit());
        }
        final expected = _perBitEqual(leftValue, rightValue);

        expect(storedValuesEqual(leftValue, rightValue), expected,
            reason: '$leftValue vs $rightValue');
        left.put(leftValue);
        right.put(rightValue);
        expect(equal.value, expected, reason: '$leftValue vs $rightValue');
      }
    }
  });
}
