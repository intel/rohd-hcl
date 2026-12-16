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
  final Map<int, DataType> _payloads = {};
  final Map<int, int> _reasons = {};
  late Set<int> _occupiedTags;
  late Set<int> _eligibleTags;
  final Map<int, int> _backoffRemaining = {};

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
        payloads: Iterable.generate(_tagCount, (index) => _payloads[index]),
        reasons: Iterable.generate(_tagCount, (index) => _reasons[index]),
        occupiedTags: _occupiedTags,
        eligibleTags: _eligibleTags,
        backoffRemaining: Iterable.generate(
            _tagCount, (index) => _backoffRemaining[index] ?? 0),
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
    _backoffRemaining.remove(tag);
    return existed;
  }

  /// Advances one clock cycle of backoff scheduling.
  void tick() {
    for (final tag in _occupiedTags) {
      final remaining = _backoffRemaining[tag] ?? 0;
      if (remaining <= 1) {
        _eligibleTags.add(tag);
        _backoffRemaining.remove(tag);
      } else {
        _backoffRemaining[tag] = remaining - 1;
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
    _backoffRemaining.remove(tag);
    return entry;
  }

  /// Clears all payload and scheduling state.
  void reset() {
    _payloads.clear();
    _reasons.clear();
    _occupiedTags = <int>{};
    _eligibleTags = <int>{};
    _backoffRemaining.clear();
  }

  /// Restores a validated payload and scheduling-sidecar image.
  @override
  void load(TaggedReplayBufferImage<DataType> image) {
    if (image.capacity != _tagCount) {
      throw ArgumentError.value(
          image.capacity, 'image', 'Must match tagCount $_tagCount.');
    }
    reset();
    for (final (index, payload) in image.payloads.indexed) {
      if (payload != null) {
        _payloads[index] = payload;
      }
      final reason = image.reasons[index];
      if (reason != null) {
        _reasons[index] = reason;
      }
      final backoff = image.backoffRemaining[index];
      if (backoff != 0) {
        _backoffRemaining[index] = backoff;
      }
    }
    _occupiedTags = Set<int>.from(image.occupiedTags);
    _eligibleTags = Set<int>.from(image.eligibleTags);
  }

  void _validateTag(int tag) {
    if (tag < 0 || tag >= _tagCount) {
      throw RangeError.range(tag, 0, _tagCount - 1, 'tag');
    }
  }
}
