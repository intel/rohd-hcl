// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reference_counted_associative_table_model.dart
// Independent reference-counted associative allocation model.
//
// 2026 September 4
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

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

  late List<ReferenceCountedAssociativeEntryImage<KeyType>?> _entries;

  /// Creates an empty reference-counted associative model.
  ReferenceCountedAssociativeTableModel({
    required this.capacity,
    required this.maximumReferences,
  }) {
    if (capacity <= 0 || maximumReferences <= 0) {
      throw ArgumentError('capacity and maximumReferences must be positive.');
    }
    _entries = List<ReferenceCountedAssociativeEntryImage<KeyType>?>.filled(
        capacity, null);
  }

  /// Current immutable logical image.
  @override
  ReferenceCountedAssociativeTableImage<KeyType> get image =>
      ReferenceCountedAssociativeTableImage(_entries);

  /// Number of allocated distinct keys.
  int get allocatedCount => image.allocatedCount;

  /// Whether every physical entry is allocated.
  bool get full => allocatedCount == capacity;

  /// Whether no physical entries are allocated.
  bool get empty => allocatedCount == 0;

  /// Finds [key] and returns its physical index and reference count.
  ({int index, int referenceCount})? lookup(KeyType key) {
    for (var index = 0; index < capacity; index++) {
      final entry = _entries[index];
      if (entry?.key == key) {
        return (index: index, referenceCount: entry!.referenceCount);
      }
    }
    return null;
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

      final freeIndex = _entries.indexOf(null);
      if (freeIndex < 0) {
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
      _entries[releaseIndex] = reclaimed
          ? null
          : ReferenceCountedAssociativeEntryImage(
              key: entry.key,
              referenceCount: entry.referenceCount - 1,
            );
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
    _entries = List<ReferenceCountedAssociativeEntryImage<KeyType>?>.filled(
        capacity, null);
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
    _entries = List<ReferenceCountedAssociativeEntryImage<KeyType>?>.from(
        image.entries);
  }
}
