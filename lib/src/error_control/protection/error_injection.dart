// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// error_injection.dart
// Implementation of Error Injection.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/exceptions.dart';

/// Generates every mask with exactly [weight] set bits.
///
/// The result is bounded by [maxMasks] to prevent accidental construction of
/// an impractically large exhaustive vector set.
List<LogicValue> exactWeightErrorMasks(
  int width,
  int weight, {
  int maxMasks = 100000,
}) {
  _validateWidth(width);
  if (weight < 0 || weight > width) {
    throw RohdHclException('Error weight must be between zero and width.');
  }
  final result = <LogicValue>[];
  void visit(int nextBit, int remaining, BigInt mask) {
    if (result.length >= maxMasks) {
      throw RohdHclException(
          'Error mask generation exceeded maxMasks=$maxMasks.');
    }
    if (remaining == 0) {
      result.add(LogicValue.ofBigInt(mask, width));
      return;
    }
    for (var bit = nextBit; bit <= width - remaining; bit++) {
      visit(bit + 1, remaining - 1, mask | (BigInt.one << bit));
    }
  }

  visit(0, weight, BigInt.zero);
  return result;
}

/// Generates masks containing one adjacent run of [length] set bits.
List<LogicValue> adjacentErrorMasks(int width, int length) {
  _validateWidth(width);
  if (length < 1 || length > width) {
    throw RohdHclException('Adjacent run length must be within the width.');
  }
  return [
    for (var start = 0; start <= width - length; start++)
      LogicValue.ofBigInt(
          ((BigInt.one << length) - BigInt.one) << start, width),
  ];
}

/// Generates masks for a burst of [length] bits at each possible start offset.
List<LogicValue> burstErrorMasks(int width, int length) =>
    adjacentErrorMasks(width, length);

/// Generates one mask for each symbol selected by [symbolWidth].
///
/// Each returned mask corrupts every bit in one symbol lane.
List<LogicValue> symbolErrorMasks(int width, int symbolWidth) {
  _validateWidth(width);
  if (symbolWidth < 1 || width % symbolWidth != 0) {
    throw RohdHclException(
        'symbolWidth must be a positive divisor of the data width.');
  }
  final symbolMask = (BigInt.one << symbolWidth) - BigInt.one;
  return [
    for (var start = 0; start < width; start += symbolWidth)
      LogicValue.ofBigInt(symbolMask << start, width),
  ];
}

/// Generates a deterministic pseudo-random sequence of error masks.
///
/// This is a test-vector generator, not a hardware random source. A zero
/// [seed] is replaced with a fixed nonzero state so the sequence remains
/// reproducible.
List<LogicValue> probabilisticErrorMasks(
  int width, {
  required int count,
  double probability = 0.5,
  int seed = 1,
}) {
  _validateWidth(width);
  if (count < 0 || probability < 0 || probability > 1) {
    throw RohdHclException(
        'count must be non-negative and probability must be in [0, 1].');
  }
  var state = seed & 0x7fffffff;
  if (state == 0) {
    state = 0x1;
  }
  final result = <LogicValue>[];
  for (var sample = 0; sample < count; sample++) {
    var mask = BigInt.zero;
    for (var bit = 0; bit < width; bit++) {
      state ^= (state << 13) & 0x7fffffff;
      state ^= state >> 17;
      state ^= (state << 5) & 0x7fffffff;
      final normalized = state / 0x7fffffff;
      if (normalized < probability) {
        mask |= BigInt.one << bit;
      }
    }
    result.add(LogicValue.ofBigInt(mask, width));
  }
  return result;
}

void _validateWidth(int width) {
  if (width < 1) {
    throw RohdHclException('Error mask width must be positive.');
  }
}
