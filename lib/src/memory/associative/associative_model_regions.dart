// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// associative_model_regions.dart
// Symbolic address-region aggregation for associative software models.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/models/sparse_memory_storage.dart';

/// A uniform, possibly sparse group of four-state lookup matches.
typedef AssociativeMatchRegion = ({LogicValue pattern, LogicValue match});

BigInt _minimum(LogicValue pattern) {
  var result = BigInt.zero;
  for (var bit = 0; bit < pattern.width; bit++) {
    if (pattern[bit] == LogicValue.one) {
      result |= BigInt.one << bit;
    }
  }
  return result;
}

LogicValue _withBit(LogicValue pattern, int bit, int value) =>
    pattern.withSet(bit, LogicValue.ofInt(value, 1));

/// Largest member of [pattern] strictly below [bound], if one exists.
BigInt? associativeRegionMaximum(LogicValue pattern, int bound) {
  if (matchingMemoryAddresses(pattern, bound) == 0) {
    return null;
  }
  var candidate = pattern;
  for (var bit = pattern.width - 1; bit >= 0; bit--) {
    if (candidate[bit].isValid) {
      continue;
    }
    final one = _withBit(candidate, bit, 1);
    candidate = matchingMemoryAddresses(one, bound) != 0
        ? one
        : _withBit(candidate, bit, 0);
  }
  return candidate.toBigInt();
}

/// Ascending concrete members, used only for explicitly dense result vectors.
Iterable<int> associativeRegionIndices(LogicValue pattern, int bound) sync* {
  if (matchingMemoryAddresses(pattern, bound) == 0) {
    return;
  }
  final bit = [
    for (var bit = pattern.width - 1; bit >= 0; bit--)
      if (!pattern[bit].isValid) bit
  ].firstOrNull;
  if (bit == null) {
    yield pattern.toInt();
    return;
  }
  yield* associativeRegionIndices(_withBit(pattern, bit, 0), bound);
  yield* associativeRegionIndices(_withBit(pattern, bit, 1), bound);
}

/// Aggregates the existing pessimistic four-state priority-selection network.
///
/// Once a selected index becomes unknown, subsequent comparisons are unknown
/// too, so remaining possible matches contribute a bitwise consensus.
({LogicValue hit, LogicValue index}) associativeRegionSelection(
    Iterable<AssociativeMatchRegion> input,
    {required int entryCount,
    required int indexWidth,
    required bool highest}) {
  final regions = input.where((region) => region.match != LogicValue.zero);
  final possible = regions.toList();
  var hit = LogicValue.zero;
  BigInt? first;
  var firstMatch = LogicValue.zero;
  BigInt? firstUnknownPositive;
  for (final region in possible) {
    hit |= region.match;
    final minimum = _minimum(region.pattern);
    if (first == null || minimum < first) {
      first = minimum;
      firstMatch = region.match;
    }
    if (region.match != LogicValue.one) {
      var positive = minimum;
      if (positive == BigInt.zero) {
        final count = matchingMemoryAddresses(region.pattern, entryCount);
        if (count < 2) {
          continue;
        }
        positive = [
          for (var bit = 0; bit < region.pattern.width; bit++)
            if (!region.pattern[bit].isValid) BigInt.one << bit
        ].first;
      }
      if (firstUnknownPositive == null || positive < firstUnknownPositive) {
        firstUnknownPositive = positive;
      }
    }
  }
  var selected = LogicValue.ofInt(0, indexWidth);
  if (first == null) {
    return (hit: hit, index: selected);
  }
  if (!highest && firstMatch == LogicValue.one) {
    selected = LogicValue.ofBigInt(first, indexWidth);
  } else if (highest && firstUnknownPositive == null) {
    var maximum = BigInt.zero;
    for (final region in possible) {
      if (region.match != LogicValue.one) {
        continue;
      }
      final candidate = associativeRegionMaximum(region.pattern, entryCount)!;
      if (candidate > maximum) {
        maximum = candidate;
      }
    }
    selected = LogicValue.ofBigInt(maximum, indexWidth);
  } else {
    final threshold = highest ? firstUnknownPositive!.toInt() : 0;
    var baseline = BigInt.zero;
    if (highest) {
      for (final region in possible) {
        if (region.match != LogicValue.one) {
          continue;
        }
        final candidate = associativeRegionMaximum(region.pattern, threshold);
        if (candidate != null && candidate > baseline) {
          baseline = candidate;
        }
      }
    }
    var all = baseline;
    var any = baseline;
    for (final region in possible) {
      if (matchingMemoryAddresses(region.pattern, entryCount) ==
          matchingMemoryAddresses(region.pattern, threshold)) {
        continue;
      }
      for (var bit = 0; bit < indexWidth; bit++) {
        final value = region.pattern[bit];
        if (value != LogicValue.zero &&
            matchingMemoryAddresses(
                    _withBit(region.pattern, bit, 1), entryCount) >
                matchingMemoryAddresses(
                    _withBit(region.pattern, bit, 1), threshold)) {
          any |= BigInt.one << bit;
        }
        if (value != LogicValue.one &&
            matchingMemoryAddresses(
                    _withBit(region.pattern, bit, 0), entryCount) >
                matchingMemoryAddresses(
                    _withBit(region.pattern, bit, 0), threshold)) {
          all &= ~(BigInt.one << bit);
        }
      }
    }
    selected = LogicValue.of([
      for (var bit = 0; bit < indexWidth; bit++)
        if (((all ^ any) & (BigInt.one << bit)) != BigInt.zero)
          LogicValue.x
        else
          LogicValue.ofBigInt((all >> bit) & BigInt.one, 1),
    ]);
  }
  return (hit: hit, index: selected);
}
