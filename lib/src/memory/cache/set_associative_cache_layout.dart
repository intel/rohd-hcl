// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// set_associative_cache_layout.dart
// Set-associative cache and predictor storage geometry.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

int _cacheLog2Ceil(int value) {
  var width = 0;
  var limit = 1;
  while (limit < value) {
    width++;
    limit <<= 1;
  }
  return width;
}

/// Immutable geometry and address mapping for set-associative storage.
///
/// Tag, data, and validity sidecars share the same `[set, way]` slot mapping.
/// The layout does not select replacement or retirement policy; callers can
/// pair it with any associative lookup and invalidation controller.
class SetAssociativeCacheLayout {
  /// Width of the incoming address.
  final int addressWidth;

  /// Number of cache sets.
  final int setCount;

  /// Number of ways in each set.
  final int wayCount;

  /// Width of one cache line payload.
  final int lineWidth;

  /// Width of the set index.
  final int setWidth;

  /// Width of the tag sidecar.
  final int tagWidth;

  /// Creates set-associative storage geometry.
  SetAssociativeCacheLayout({
    required this.addressWidth,
    required this.setCount,
    required this.wayCount,
    required this.lineWidth,
  })  : setWidth = max(1, _cacheLog2Ceil(setCount)),
        tagWidth = addressWidth - max(1, _cacheLog2Ceil(setCount)),
        assert(addressWidth > 0, 'Address width must be positive.'),
        assert(setCount > 0, 'Set count must be positive.'),
        assert(wayCount > 0, 'Way count must be positive.'),
        assert(lineWidth > 0, 'Line width must be positive.') {
    if (addressWidth < 1 ||
        setCount < 1 ||
        wayCount < 1 ||
        lineWidth < 1 ||
        (setCount & (setCount - 1)) != 0 ||
        tagWidth < 1) {
      throw ArgumentError(
        'Address width, set count, way count, and line width must be valid; '
        'set count must be a power of two and leave tag bits.',
      );
    }
  }

  /// Total number of tag/data/valid slots.
  int get entryCount => setCount * wayCount;

  /// Returns the set selected by [address].
  int setForAddress(int address) => address & (setCount - 1);

  /// Returns the tag selected by [address].
  int tagForAddress(int address) => address >> setWidth;

  /// Returns the flattened sidecar index for [set] and [way].
  int slotFor(int set, int way) {
    if (set < 0 || set >= setCount || way < 0 || way >= wayCount) {
      throw RangeError('Set and way must be within the configured geometry.');
    }
    return set * wayCount + way;
  }
}
