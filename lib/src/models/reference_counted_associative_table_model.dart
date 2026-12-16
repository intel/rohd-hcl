// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reference_counted_associative_table_model.dart
// Independent reference-counted associative allocation model.
//
// 2026 September 4
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';

import 'package:rohd_hcl/src/memory/state/logical_state_images.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';

/// Result of one reference-counted associative-table model cycle.
class ReferenceCountedAssociativeCycleResult {
  /// Whether an acquire was accepted.
  final bool acquireAccepted;

  /// Physical acquired index, or `null` when no acquire was accepted.
  final int? acquireIndex;

  /// Whether an accepted acquire merged an existing key.
  final bool acquireExisting;

  /// Whether an acquire exceeded the configured reference limit.
  final bool referenceOverflow;

  /// Whether a release was accepted.
  final bool releaseAccepted;

  /// Whether an accepted release reclaimed its physical entry.
  final bool reclaimed;

  /// Whether a release named an invalid or unallocated index.
  final bool invalidRelease;

  /// Whether acquire and release were requested together.
  final bool operationConflict;

  /// Creates reference-counted cycle results.
  const ReferenceCountedAssociativeCycleResult({
    required this.acquireAccepted,
    required this.acquireIndex,
    required this.acquireExisting,
    required this.referenceOverflow,
    required this.releaseAccepted,
    required this.reclaimed,
    required this.invalidRelease,
    required this.operationConflict,
  });
}

/// Independent model of associative allocation and reference counting.
///
/// Misses allocate the lowest free physical index, matching
/// `ReadyValidIndexPool`'s default ownership order. A simultaneous acquire and
/// release is rejected as an operation conflict.
class ReferenceCountedAssociativeTableModel<KeyType extends Object>
    with
        SoftwareStateTransactionEndpoint<
            ReferenceCountedAssociativeTableImage<KeyType>> {
  /// Number of distinct keys that can be allocated.
  final int capacity;

  /// Largest live reference count for one key.
  final int maximumReferences;

  final Map<int, ReferenceCountedAssociativeEntryImage<KeyType>> _entries = {};
  final Map<KeyType, int> _indices = {};
  final SplayTreeSet<int> _released = SplayTreeSet<int>();
  int _nextIndex = 0;

  /// Creates an empty reference-counted associative model.
  ReferenceCountedAssociativeTableModel({
    required this.capacity,
    required this.maximumReferences,
  }) {
    if (capacity <= 0 || maximumReferences <= 0) {
      throw ArgumentError('capacity and maximumReferences must be positive.');
    }
  }

  /// Current immutable logical image.
  @override
  ReferenceCountedAssociativeTableImage<KeyType> get image =>
      ReferenceCountedAssociativeTableImage(
          Iterable.generate(capacity, (index) => _entries[index]));

  /// Number of allocated distinct keys.
  int get allocatedCount => _entries.length;

  /// Whether every physical entry is allocated.
  bool get full => allocatedCount == capacity;

  /// Whether no physical entries are allocated.
  bool get empty => allocatedCount == 0;

  /// Finds [key] and returns its physical index and reference count.
  ({int index, int referenceCount})? lookup(KeyType key) {
    final index = _indices[key];
    return index == null
        ? null
        : (index: index, referenceCount: _entries[index]!.referenceCount);
  }

  /// Applies an optional acquire or release with hardware-equivalent conflict
  /// handling.
  ReferenceCountedAssociativeCycleResult applyCycle({
    KeyType? acquireKey,
    int? releaseIndex,
  }) {
    if (acquireKey != null && releaseIndex != null) {
      return const ReferenceCountedAssociativeCycleResult(
        acquireAccepted: false,
        acquireIndex: null,
        acquireExisting: false,
        referenceOverflow: false,
        releaseAccepted: false,
        reclaimed: false,
        invalidRelease: false,
        operationConflict: true,
      );
    }

    if (acquireKey != null) {
      final existing = lookup(acquireKey);
      if (existing != null) {
        if (existing.referenceCount == maximumReferences) {
          return const ReferenceCountedAssociativeCycleResult(
            acquireAccepted: false,
            acquireIndex: null,
            acquireExisting: false,
            referenceOverflow: true,
            releaseAccepted: false,
            reclaimed: false,
            invalidRelease: false,
            operationConflict: false,
          );
        }
        _entries[existing.index] = ReferenceCountedAssociativeEntryImage(
          key: acquireKey,
          referenceCount: existing.referenceCount + 1,
        );
        return ReferenceCountedAssociativeCycleResult(
          acquireAccepted: true,
          acquireIndex: existing.index,
          acquireExisting: true,
          referenceOverflow: false,
          releaseAccepted: false,
          reclaimed: false,
          invalidRelease: false,
          operationConflict: false,
        );
      }

      if (full) {
        return const ReferenceCountedAssociativeCycleResult(
          acquireAccepted: false,
          acquireIndex: null,
          acquireExisting: false,
          referenceOverflow: false,
          releaseAccepted: false,
          reclaimed: false,
          invalidRelease: false,
          operationConflict: false,
        );
      }
      final freeIndex = _released.isEmpty ? _nextIndex++ : _released.first;
      _released.remove(freeIndex);
      _indices[acquireKey] = freeIndex;
      _entries[freeIndex] = ReferenceCountedAssociativeEntryImage(
        key: acquireKey,
        referenceCount: 1,
      );
      return ReferenceCountedAssociativeCycleResult(
        acquireAccepted: true,
        acquireIndex: freeIndex,
        acquireExisting: false,
        referenceOverflow: false,
        releaseAccepted: false,
        reclaimed: false,
        invalidRelease: false,
        operationConflict: false,
      );
    }

    if (releaseIndex != null) {
      final valid = releaseIndex >= 0 &&
          releaseIndex < capacity &&
          _entries[releaseIndex] != null;
      if (!valid) {
        return const ReferenceCountedAssociativeCycleResult(
          acquireAccepted: false,
          acquireIndex: null,
          acquireExisting: false,
          referenceOverflow: false,
          releaseAccepted: false,
          reclaimed: false,
          invalidRelease: true,
          operationConflict: false,
        );
      }
      final entry = _entries[releaseIndex]!;
      final reclaimed = entry.referenceCount == 1;
      if (reclaimed) {
        _entries.remove(releaseIndex);
        _indices.remove(entry.key);
        _released.add(releaseIndex);
      } else {
        _entries[releaseIndex] = ReferenceCountedAssociativeEntryImage(
          key: entry.key,
          referenceCount: entry.referenceCount - 1,
        );
      }
      return ReferenceCountedAssociativeCycleResult(
        acquireAccepted: false,
        acquireIndex: null,
        acquireExisting: false,
        referenceOverflow: false,
        releaseAccepted: true,
        reclaimed: reclaimed,
        invalidRelease: false,
        operationConflict: false,
      );
    }

    return const ReferenceCountedAssociativeCycleResult(
      acquireAccepted: false,
      acquireIndex: null,
      acquireExisting: false,
      referenceOverflow: false,
      releaseAccepted: false,
      reclaimed: false,
      invalidRelease: false,
      operationConflict: false,
    );
  }

  /// Clears all allocations and reference counts.
  void reset() {
    _entries.clear();
    _indices.clear();
    _released.clear();
    _nextIndex = 0;
  }

  /// Replaces model state from a compatible image.
  @override
  void load(ReferenceCountedAssociativeTableImage<KeyType> image) {
    if (image.capacity != capacity ||
        image.entries
            .whereType<ReferenceCountedAssociativeEntryImage<KeyType>>()
            .any((entry) => entry.referenceCount > maximumReferences)) {
      throw ArgumentError(
          'Image capacity and reference counts must fit this model.');
    }
    reset();
    _nextIndex = image.entries.lastIndexWhere((entry) => entry != null) + 1;
    for (var index = 0; index < _nextIndex; index++) {
      final entry = image.entries[index];
      if (entry != null) {
        _entries[index] = entry;
        _indices[entry.key] = index;
      } else {
        _released.add(index);
      }
    }
  }
}
