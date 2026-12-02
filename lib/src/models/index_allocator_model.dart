// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// index_allocator_model.dart
// Independent FIFO-reuse index allocator ownership model.
//
// 2026 September 4
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';

import 'package:rohd_hcl/src/memory/state/logical_state_images.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';

/// Result of returning an index to [IndexAllocatorModel].
class IndexAllocatorReleaseResult {
  /// Whether [index] was outside the configured domain.
  final bool invalidRelease;

  /// Whether [index] was already available.
  final bool doubleRelease;

  /// Whether ownership was successfully returned.
  bool get accepted => !invalidRelease && !doubleRelease;

  /// Index named by the release.
  final int index;

  /// Creates an allocator release result.
  const IndexAllocatorReleaseResult({
    required this.index,
    required this.invalidRelease,
    required this.doubleRelease,
  });
}

/// Transaction-level model of FIFO-reuse index allocation.
///
/// Free indices form a queue: allocation takes the head and an accepted
/// release appends to the tail, as in `MemoryIndexAllocatorCore` and
/// `FreeIndexQueueCore`. Within one clock edge, apply an accepted allocation
/// before an accepted release. The model tracks only public ownership and free
/// order. It intentionally omits an irrevocable channel's temporarily retained
/// offer and an implementation's initialization or prefetch latency, which are
/// protocol state rather than allocated index state.
class IndexAllocatorModel
    with SoftwareStateTransactionEndpoint<IndexAllocatorOwnershipImage> {
  /// Number of managed indices.
  final int capacity;

  final List<int> _initiallyFree;
  final Queue<int> _free = Queue<int>();

  /// Creates an index allocator model.
  ///
  /// When `initiallyAvailableIndices` is omitted, every index starts free in
  /// ascending order; otherwise they are offered in the given order.
  IndexAllocatorModel({
    required this.capacity,
    Iterable<int>? initiallyAvailableIndices,
  }) : _initiallyFree = _initialFree(capacity, initiallyAvailableIndices) {
    reset();
  }

  static List<int> _initialFree(
      int capacity, Iterable<int>? initiallyAvailableIndices) {
    if (capacity <= 0) {
      throw ArgumentError.value(capacity, 'capacity', 'Must be positive.');
    }
    final available = List<int>.unmodifiable(
        initiallyAvailableIndices ?? Iterable<int>.generate(capacity));
    if (available.any((index) => index < 0 || index >= capacity) ||
        available.toSet().length != available.length) {
      throw ArgumentError(
          'Initially available indices must be unique and in range.');
    }
    return available;
  }

  /// Current immutable ownership image.
  @override
  IndexAllocatorOwnershipImage get image {
    final free = _free.toSet();
    return IndexAllocatorOwnershipImage(
      capacity: capacity,
      allocatedIndices: [
        for (var index = 0; index < capacity; index++)
          if (!free.contains(index)) index,
      ],
    );
  }

  /// Number of indices available for allocation.
  int get availableCount => _free.length;

  /// Whether no index is available.
  bool get exhausted => availableCount == 0;

  /// Index at the head of the free queue, without acquiring it.
  int? get offeredIndex => _free.isEmpty ? null : _free.first;

  /// Acquires and returns the index at the head of the free queue.
  int? allocate() => _free.isEmpty ? null : _free.removeFirst();

  /// Returns ownership of [index] to the tail of the free queue.
  IndexAllocatorReleaseResult release(int index) {
    final inRange = index >= 0 && index < capacity;
    final wasAllocated = inRange && !_free.contains(index);
    if (wasAllocated) {
      _free.addLast(index);
    }
    return IndexAllocatorReleaseResult(
      index: index,
      invalidRelease: !inRange,
      doubleRelease: inRange && !wasAllocated,
    );
  }

  /// Restores the configured reset ownership and free order.
  void reset() {
    _free
      ..clear()
      ..addAll(_initiallyFree);
  }

  /// Replaces ownership from a compatible image.
  ///
  /// The image records ownership only, so free indices are queued in
  /// ascending order.
  @override
  void load(IndexAllocatorOwnershipImage image) {
    if (image.capacity != capacity) {
      throw ArgumentError.value(
          image.capacity, 'image', 'Must match capacity $capacity.');
    }
    _free
      ..clear()
      ..addAll(image.freeIndices);
  }
}
