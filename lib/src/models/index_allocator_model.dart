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
/// release appends to the tail, as in `MemoryIndexAllocator` and
/// `FreeIndexQueue`. Within one clock edge, apply an accepted allocation
/// before an accepted release. The model tracks only public ownership and free
/// order. It intentionally omits an irrevocable channel's temporarily retained
/// offer and an implementation's initialization or prefetch latency, which are
/// protocol state rather than allocated index state.
class IndexAllocatorModel
    with SoftwareStateTransactionEndpoint<IndexAllocatorOwnershipImage> {
  /// Number of managed indices.
  final int capacity;

  final List<int>? _initiallyFree;
  late final Map<int, int>? _initialPositions;
  List<int>? _availableInitial;
  Map<int, int>? _availablePositions;
  int _nextInitial = 0;
  final Queue<int> _free = Queue<int>();
  final Set<int> _returned = {};

  /// Creates an index allocator model.
  ///
  /// When `initiallyAvailableIndices` is omitted, every index starts free in
  /// ascending order; otherwise they are offered in the given order.
  IndexAllocatorModel({
    required this.capacity,
    Iterable<int>? initiallyAvailableIndices,
  }) : _initiallyFree = _initialFree(capacity, initiallyAvailableIndices) {
    _initialPositions = _positions(_initiallyFree);
    reset();
  }

  static List<int>? _initialFree(
      int capacity, Iterable<int>? initiallyAvailableIndices) {
    if (capacity <= 0) {
      throw ArgumentError.value(capacity, 'capacity', 'Must be positive.');
    }
    if (initiallyAvailableIndices == null) {
      return null;
    }
    final available = List<int>.unmodifiable(initiallyAvailableIndices);
    if (available.any((index) => index < 0 || index >= capacity) ||
        available.toSet().length != available.length) {
      throw ArgumentError(
          'Initially available indices must be unique and in range.');
    }
    return available;
  }

  static Map<int, int>? _positions(List<int>? indices) => indices == null
      ? null
      : {for (final (position, index) in indices.indexed) index: position};

  int get _initialCount => _availableInitial?.length ?? capacity;

  bool _isFree(int index) {
    final position =
        _availablePositions == null ? index : _availablePositions![index];
    return (position != null && position >= _nextInitial) ||
        _returned.contains(index);
  }

  /// Current immutable ownership image.
  @override
  IndexAllocatorOwnershipImage get image => IndexAllocatorOwnershipImage(
        capacity: capacity,
        allocatedIndices: [
          for (var index = 0; index < capacity; index++)
            if (!_isFree(index)) index,
        ],
      );

  /// Number of indices available for allocation.
  int get availableCount => _initialCount - _nextInitial + _free.length;

  /// Whether no index is available.
  bool get exhausted => availableCount == 0;

  /// Index at the head of the free queue, without acquiring it.
  int? get offeredIndex => _nextInitial < _initialCount
      ? (_availableInitial?[_nextInitial] ?? _nextInitial)
      : _free.firstOrNull;

  /// Acquires and returns the index at the head of the free queue.
  int? allocate() {
    if (_nextInitial < _initialCount) {
      final index = _availableInitial?[_nextInitial] ?? _nextInitial;
      _nextInitial++;
      return index;
    }
    if (_free.isEmpty) {
      return null;
    }
    final index = _free.removeFirst();
    _returned.remove(index);
    return index;
  }

  /// Returns ownership of [index] to the tail of the free queue.
  IndexAllocatorReleaseResult release(int index) {
    final inRange = index >= 0 && index < capacity;
    final wasAllocated = inRange && !_isFree(index);
    if (wasAllocated) {
      _free.addLast(index);
      _returned.add(index);
    }
    return IndexAllocatorReleaseResult(
      index: index,
      invalidRelease: !inRange,
      doubleRelease: inRange && !wasAllocated,
    );
  }

  /// Restores the configured reset ownership and free order.
  void reset() {
    _availableInitial = _initiallyFree;
    _availablePositions = _initialPositions;
    _nextInitial = 0;
    _free.clear();
    _returned.clear();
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
    _availableInitial = image.freeIndices.toList(growable: false);
    _availablePositions = _positions(_availableInitial);
    _nextInitial = 0;
    _free.clear();
    _returned.clear();
  }
}
