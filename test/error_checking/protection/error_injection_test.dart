// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// error_injection_test.dart
// Tests for Error Injection.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('generates exhaustive exact-weight masks', () {
    final masks = exactWeightErrorMasks(4, 2);
    expect(masks, hasLength(6));
    expect(
        masks.map((mask) => mask.toInt()), containsAll([3, 5, 6, 9, 10, 12]));
  });

  test('generates adjacent, burst, and symbol masks', () {
    expect(adjacentErrorMasks(8, 3).map((mask) => mask.toInt()),
        [7, 14, 28, 56, 112, 224]);
    expect(burstErrorMasks(8, 2), adjacentErrorMasks(8, 2));
    expect(symbolErrorMasks(16, 8).map((mask) => mask.toInt()), [0xff, 0xff00]);
  });

  test('generates deterministic probabilistic masks', () {
    final first = probabilisticErrorMasks(8, count: 4, seed: 17);
    final second = probabilisticErrorMasks(8, count: 4, seed: 17);
    expect(first, second);
    expect(
        probabilisticErrorMasks(8, count: 1, probability: 0).single.toInt(), 0);
    expect(probabilisticErrorMasks(8, count: 1, probability: 1).single.toInt(),
        0xff);
  });

  test('protection codec validates widths and preserves functors', () {
    final codec = ProtectionCodec<Logic, Logic>(
      identity: 'identity',
      logicalWidth: 8,
      protectedWidth: 8,
      encode: (input) => input,
      decode: (input) => input,
    );
    expect(codec.encode, isNotNull);
    expect(codec.decode, isNotNull);
    expect(
        () => ProtectionCodec<Logic, Logic>(
              identity: 'invalid',
              logicalWidth: 0,
              protectedWidth: 8,
              encode: (input) => input,
              decode: (input) => input,
            ),
        throwsA(isA<RohdHclException>()));
  });
}
