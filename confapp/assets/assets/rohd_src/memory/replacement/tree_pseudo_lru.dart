// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tree_pseudo_lru.dart
// Integer software formulation of tree pseudo-LRU replacement.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

/// Tree pseudo-LRU replacement over integer state and masks.
///
/// This is the software form of the recursive formulation used by
/// `TreePseudoLruReplacement`: the entries `[start, end)` of a node split at
/// `middle = (start + end) ~/ 2`, the node's left child is `2 * node + 1` and
/// its right child is `2 * node + 2`. State bit `node` is one when the left
/// half was used more recently, so the right half is preferred for
/// replacement. Each operation walks one root-to-leaf path, so updates and
/// selections take time proportional to the tree depth.
///
/// State and candidate masks use bit `i` for node or entry `i`, which limits
/// [entryCount] to [nativeMaskBits].
class TreePseudoLru {
  /// Low integer bits usable as a mask: 31 on the web, otherwise 63.
  static const int nativeMaskBits = identical(0, 0.0) ? 31 : 63;

  /// Number of entries; a power of two.
  final int entryCount;

  /// Creates the algorithm for [entryCount] entries.
  TreePseudoLru(this.entryCount) {
    if (entryCount < 1 || (entryCount & (entryCount - 1)) != 0) {
      throw ArgumentError.value(
          entryCount, 'entryCount', 'Must be a positive power of two.');
    }
    if (entryCount > nativeMaskBits) {
      throw ArgumentError.value(entryCount, 'entryCount',
          'Must fit in $nativeMaskBits integer mask bits.');
    }
  }

  /// Number of state bits, matching the hardware register.
  int get stateWidth => entryCount == 1 ? 1 : entryCount - 1;

  /// Returns [state] after using [index], marking its path most recent.
  int touch(int state, int index) {
    var node = 0;
    var start = 0;
    var end = entryCount;
    var next = state;
    while (end - start > 1) {
      final middle = (start + end) >> 1;
      if (index < middle) {
        next |= 1 << node;
        node = 2 * node + 1;
        end = middle;
      } else {
        next &= ~(1 << node);
        node = 2 * node + 2;
        start = middle;
      }
    }
    return next;
  }

  /// The entry [state] selects among [candidates], or `null` if none.
  ///
  /// At each node, a set state bit prefers the right half when it holds a
  /// candidate; a clear bit prefers the left half when it holds one.
  int? select(int state, int candidates) {
    if (candidates == 0) {
      return null;
    }
    var node = 0;
    var start = 0;
    var end = entryCount;
    while (end - start > 1) {
      final middle = (start + end) >> 1;
      final half = middle - start;
      final leftHas = (candidates >> start) & ((1 << half) - 1) != 0;
      final rightHas = (candidates >> middle) & ((1 << half) - 1) != 0;
      final chooseRight =
          (state >> node) & 1 == 1 ? rightHas : !leftHas && rightHas;
      if (chooseRight) {
        node = 2 * node + 2;
        start = middle;
      } else {
        node = 2 * node + 1;
        end = middle;
      }
    }
    return start;
  }
}
