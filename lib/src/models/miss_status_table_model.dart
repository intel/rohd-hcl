// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// miss_status_table_model.dart
// Independent cache-miss merge and lifecycle model.
//
// 2026 September 4
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';

import 'package:rohd_hcl/src/memory/state/logical_state_images.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';

/// State supplied when acquiring a cache-line miss.
class MissStatusModelAcquire<LineAddressType extends Object,
    TransactionTagType extends Object, MetadataType extends Object> {
  /// Cache-line address to merge or allocate.
  final LineAddressType lineAddress;

  /// Transaction tag retained for a newly allocated miss.
  final TransactionTagType transactionTag;

  /// Metadata retained for a newly allocated miss.
  final MetadataType metadata;

  /// Initial external-request state for a new miss.
  final bool issued;

  /// Initial completion state for a new miss.
  final bool completed;

  /// Creates a miss-status acquire request.
  const MissStatusModelAcquire({
    required this.lineAddress,
    required this.transactionTag,
    required this.metadata,
    this.issued = false,
    this.completed = false,
  });
}

/// Result of acquiring or merging a miss-status entry.
class MissStatusModelAcquireResult {
  /// Whether the request was accepted.
  final bool accepted;

  /// Physical entry index, or `null` when rejected.
  final int? index;

  /// Whether the request merged an allocated line.
  final bool existing;

  /// Whether the line had reached its merge limit.
  final bool mergeOverflow;

  /// Creates a miss-status acquire result.
  const MissStatusModelAcquireResult({
    required this.accepted,
    required this.index,
    required this.existing,
    required this.mergeOverflow,
  });
}

/// Result of releasing one merged miss reference.
class MissStatusModelReleaseResult {
  /// Whether the release was accepted.
  final bool accepted;

  /// Whether the release reclaimed the physical entry.
  final bool reclaimed;

  /// Whether the index was invalid or unallocated.
  final bool invalidRelease;

  /// Creates a miss-status release result.
  const MissStatusModelReleaseResult({
    required this.accepted,
    required this.reclaimed,
    required this.invalidRelease,
  });
}

/// Independent software model of miss merging and lifecycle state.
///
/// An equal line address increments its merge count without replacing the
/// transaction tag or metadata established by the first acquire. Misses
/// allocate the lowest free physical index. Issue and completion updates name
/// physical indices, matching `CombinationalMissStatusTable`'s public tag
/// streams.
class MissStatusTableModel<LineAddressType extends Object,
        TransactionTagType extends Object, MetadataType extends Object>
    with
        SoftwareStateTransactionEndpoint<
            MissStatusTableImage<LineAddressType, TransactionTagType,
                MetadataType>> {
  /// Number of distinct line misses.
  final int capacity;

  /// Maximum requests merged into one line miss.
  final int maximumMerges;

  final Map<
      int,
      MissStatusEntryImage<LineAddressType, TransactionTagType,
          MetadataType>> _entries = {};
  final Map<LineAddressType, int> _indices = {};
  final SplayTreeSet<int> _released = SplayTreeSet<int>();
  int _nextIndex = 0;

  /// Creates an empty miss-status model.
  MissStatusTableModel({
    required this.capacity,
    required this.maximumMerges,
  }) {
    if (capacity <= 0 || maximumMerges <= 0) {
      throw ArgumentError('capacity and maximumMerges must be positive.');
    }
  }

  /// Current immutable logical image.
  @override
  MissStatusTableImage<LineAddressType, TransactionTagType, MetadataType>
      get image => MissStatusTableImage(
          Iterable.generate(capacity, (index) => _entries[index]));

  /// Number of allocated distinct line misses.
  int get allocatedCount => _entries.length;

  /// Whether every physical entry is allocated.
  bool get full => allocatedCount == capacity;

  /// Finds a line miss and returns its physical index and logical state.
  ({
    int index,
    MissStatusEntryImage<LineAddressType, TransactionTagType,
        MetadataType> entry
  })? lookup(LineAddressType lineAddress) {
    final index = _indices[lineAddress];
    return index == null ? null : (index: index, entry: _entries[index]!);
  }

  /// Merges an equal line or allocates a new miss.
  MissStatusModelAcquireResult acquire(
      MissStatusModelAcquire<LineAddressType, TransactionTagType, MetadataType>
          request) {
    final existing = lookup(request.lineAddress);
    if (existing != null) {
      if (existing.entry.mergeCount == maximumMerges) {
        return MissStatusModelAcquireResult(
          accepted: false,
          index: existing.index,
          existing: true,
          mergeOverflow: true,
        );
      }
      _entries[existing.index] = MissStatusEntryImage(
        lineAddress: existing.entry.lineAddress,
        transactionTag: existing.entry.transactionTag,
        metadata: existing.entry.metadata,
        mergeCount: existing.entry.mergeCount + 1,
        issued: existing.entry.issued,
        completed: existing.entry.completed,
      );
      return MissStatusModelAcquireResult(
        accepted: true,
        index: existing.index,
        existing: true,
        mergeOverflow: false,
      );
    }

    if (full) {
      return const MissStatusModelAcquireResult(
        accepted: false,
        index: null,
        existing: false,
        mergeOverflow: false,
      );
    }
    final freeIndex = _released.isEmpty ? _nextIndex++ : _released.first;
    _released.remove(freeIndex);
    _indices[request.lineAddress] = freeIndex;
    _entries[freeIndex] = MissStatusEntryImage(
      lineAddress: request.lineAddress,
      transactionTag: request.transactionTag,
      metadata: request.metadata,
      mergeCount: 1,
      issued: request.issued,
      completed: request.completed,
    );
    return MissStatusModelAcquireResult(
      accepted: true,
      index: freeIndex,
      existing: false,
      mergeOverflow: false,
    );
  }

  /// Releases one merged reference by physical [index].
  MissStatusModelReleaseResult release(int index) {
    if (index < 0 || index >= capacity || _entries[index] == null) {
      return const MissStatusModelReleaseResult(
        accepted: false,
        reclaimed: false,
        invalidRelease: true,
      );
    }
    final entry = _entries[index]!;
    final reclaimed = entry.mergeCount == 1;
    if (reclaimed) {
      _entries.remove(index);
      _indices.remove(entry.lineAddress);
      _released.add(index);
    } else {
      _entries[index] = MissStatusEntryImage(
        lineAddress: entry.lineAddress,
        transactionTag: entry.transactionTag,
        metadata: entry.metadata,
        mergeCount: entry.mergeCount - 1,
        issued: entry.issued,
        completed: entry.completed,
      );
    }
    return MissStatusModelReleaseResult(
      accepted: true,
      reclaimed: reclaimed,
      invalidRelease: false,
    );
  }

  /// Marks the physical entry at [index] as issued.
  ///
  /// Returns `false` when [index] is invalid or unallocated.
  bool issue(int index) => _updateLifecycle(index, issued: true);

  /// Marks the physical entry at [index] as completed.
  ///
  /// Returns `false` when [index] is invalid or unallocated.
  bool complete(int index) => _updateLifecycle(index, completed: true);

  bool _updateLifecycle(int index, {bool? issued, bool? completed}) {
    if (index < 0 || index >= capacity || _entries[index] == null) {
      return false;
    }
    final entry = _entries[index]!;
    _entries[index] = MissStatusEntryImage(
      lineAddress: entry.lineAddress,
      transactionTag: entry.transactionTag,
      metadata: entry.metadata,
      mergeCount: entry.mergeCount,
      issued: issued ?? entry.issued,
      completed: completed ?? entry.completed,
    );
    return true;
  }

  /// Clears all miss and lifecycle state.
  void reset() {
    _entries.clear();
    _indices.clear();
    _released.clear();
    _nextIndex = 0;
  }

  /// Replaces model state from a compatible image.
  @override
  void load(
      MissStatusTableImage<LineAddressType, TransactionTagType, MetadataType>
          image) {
    if (image.capacity != capacity ||
        image.entries
            .whereType<
                MissStatusEntryImage<LineAddressType, TransactionTagType,
                    MetadataType>>()
            .any((entry) => entry.mergeCount > maximumMerges)) {
      throw ArgumentError(
          'Image capacity and merge counts must fit this model.');
    }
    reset();
    _nextIndex = image.entries.lastIndexWhere((entry) => entry != null) + 1;
    for (var index = 0; index < _nextIndex; index++) {
      final entry = image.entries[index];
      if (entry != null) {
        _entries[index] = entry;
        _indices[entry.lineAddress] = index;
      } else {
        _released.add(index);
      }
    }
  }
}
