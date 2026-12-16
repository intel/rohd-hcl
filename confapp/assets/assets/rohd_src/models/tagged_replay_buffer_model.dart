// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_replay_buffer_model.dart
// Software replay payload and scheduling-sidecar model.
//
// 2026 September 19
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/src/memory/state/logical_state_images.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';

/// One replay payload selected from [TaggedReplayBufferModel].
class TaggedReplayModelEntry<DataType extends Object> {
  /// Payload retained for replay.
  final DataType data;

  /// Policy-defined replay reason.
  final int reason;

  /// Creates a replay model entry.
  const TaggedReplayModelEntry(this.data, this.reason);
}

/// Software model of replay payloads and scheduling sidecars.
///
/// The model keeps occupancy, eligibility, and backoff state independent from
/// payload storage and exposes the same logical image used for snapshot and
/// restore.
class TaggedReplayBufferModel<DataType extends Object>
    with SoftwareStateTransactionEndpoint<TaggedReplayBufferImage<DataType>> {
  final int _tagCount;
  final int _backoffCycles;
  late List<DataType?> _payloads;
  late List<int?> _reasons;
  late Set<int> _occupiedTags;
  late Set<int> _eligibleTags;
  late List<int> _backoffRemaining;

  /// Creates an empty replay buffer model.
  TaggedReplayBufferModel({
    required int tagCount,
    int backoffCycles = 0,
  })  : _tagCount = tagCount,
        _backoffCycles = backoffCycles {
    if (tagCount < 1 || backoffCycles < 0) {
      throw ArgumentError('tagCount must be positive and backoffCycles '
          'must not be negative.');
    }
    reset();
  }

  /// Current replay payload and scheduling-sidecar image.
  @override
  TaggedReplayBufferImage<DataType> get image => TaggedReplayBufferImage(
        payloads: _payloads,
        reasons: _reasons,
        occupiedTags: _occupiedTags,
        eligibleTags: _eligibleTags,
        backoffRemaining: _backoffRemaining,
      );

  /// Offers a replay when its tag is not already occupied.
  bool offer(int tag, DataType data, int reason) {
    _validateTag(tag);
    if (_occupiedTags.contains(tag)) {
      return false;
    }
    _payloads[tag] = data;
    _reasons[tag] = reason;
    _occupiedTags.add(tag);
    _eligibleTags.remove(tag);
    _backoffRemaining[tag] = _backoffCycles;
    return true;
  }

  /// Cancels a retained replay and reports whether one existed.
  bool cancel(int tag) {
    _validateTag(tag);
    final existed = _occupiedTags.remove(tag);
    _eligibleTags.remove(tag);
    _backoffRemaining[tag] = 0;
    return existed;
  }

  /// Advances one clock cycle of backoff scheduling.
  void tick() {
    for (final tag in _occupiedTags) {
      if (_backoffRemaining[tag] == 0) {
        _eligibleTags.add(tag);
      } else {
        _backoffRemaining[tag]--;
        if (_backoffRemaining[tag] == 0) {
          _eligibleTags.add(tag);
        }
      }
    }
  }

  /// Accepts and removes an eligible replay, or returns `null`.
  TaggedReplayModelEntry<DataType>? select(int tag) {
    _validateTag(tag);
    if (!_eligibleTags.remove(tag)) {
      return null;
    }
    final entry =
        TaggedReplayModelEntry<DataType>(_payloads[tag]!, _reasons[tag]!);
    _occupiedTags.remove(tag);
    _backoffRemaining[tag] = 0;
    return entry;
  }

  /// Clears all payload and scheduling state.
  void reset() {
    _payloads = List<DataType?>.filled(_tagCount, null);
    _reasons = List<int?>.filled(_tagCount, null);
    _occupiedTags = <int>{};
    _eligibleTags = <int>{};
    _backoffRemaining = List<int>.filled(_tagCount, 0);
  }

  /// Restores a validated payload and scheduling-sidecar image.
  @override
  void load(TaggedReplayBufferImage<DataType> image) {
    if (image.capacity != _tagCount) {
      throw ArgumentError.value(
          image.capacity, 'image', 'Must match tagCount $_tagCount.');
    }
    _payloads = List<DataType?>.from(image.payloads);
    _reasons = List<int?>.from(image.reasons);
    _occupiedTags = Set<int>.from(image.occupiedTags);
    _eligibleTags = Set<int>.from(image.eligibleTags);
    _backoffRemaining = List<int>.from(image.backoffRemaining);
  }

  void _validateTag(int tag) {
    if (tag < 0 || tag >= _tagCount) {
      throw RangeError.index(tag, _payloads, 'tag');
    }
  }
}
