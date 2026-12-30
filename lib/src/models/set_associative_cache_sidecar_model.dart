// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// set_associative_cache_sidecar_model.dart
// Implementation of Set Associative Cache Sidecar Model.
//
// 2026 September 19
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';

import 'package:rohd_hcl/src/memory/state/logical_state_images.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';

/// Independent logical model of set-associative tag/data/valid sidecars.
///
/// To model `SetAssociativeCacheSidecars` on one clock edge, apply an update
/// before same-edge invalidations: invalidation wins the validity of the slot
/// while the tag and payload are still written.
class SetAssociativeCacheSidecarModel<DataType extends Object>
    with
        SoftwareStateTransactionEndpoint<
            SetAssociativeCacheSidecarImage<DataType>> {
  /// Number of cache sets.
  final int setCount;

  /// Number of ways per set.
  final int wayCount;

  final Map<int, int> _tags = {};
  final Map<int, DataType> _payloads = {};
  final Set<int> _allocatedSlots = {};
  final Map<(int, int), SplayTreeSet<int>> _waysByTag = {};

  /// Creates an empty sidecar model.
  SetAssociativeCacheSidecarModel({
    required this.setCount,
    required this.wayCount,
  }) {
    if (setCount <= 0 || wayCount <= 0) {
      throw ArgumentError('Set and way counts must be positive.');
    }
    reset();
  }

  /// Current atomic tag/payload/validity image.
  @override
  SetAssociativeCacheSidecarImage<DataType> get image =>
      SetAssociativeCacheSidecarImage(
        setCount: setCount,
        wayCount: wayCount,
        tags: Iterable.generate(setCount * wayCount, (index) => _tags[index]),
        payloads:
            Iterable.generate(setCount * wayCount, (index) => _payloads[index]),
        allocatedSlots: _allocatedSlots,
      );

  /// Updates one sidecar slot.
  void update({
    required int set,
    required int way,
    required int tag,
    required DataType data,
    required bool valid,
  }) {
    final index = _slot(set, way);
    invalidate(set: set, way: way);
    _tags[index] = tag;
    _payloads[index] = data;
    if (valid) {
      _allocatedSlots.add(index);
      (_waysByTag[(set, tag)] ??= SplayTreeSet<int>()).add(way);
    }
  }

  /// Finds the lowest valid way of [set] whose tag is [tag].
  ///
  /// As in `SetAssociativeCacheSidecars`, a miss reports way zero and no
  /// payload.
  ({bool hit, int way, DataType? data}) lookup(
      {required int set, required int tag}) {
    _slot(set, 0);
    final ways = _waysByTag[(set, tag)];
    if (ways != null) {
      final way = ways.first;
      return (hit: true, way: way, data: _payloads[_slot(set, way)]);
    }
    return (hit: false, way: 0, data: null);
  }

  /// Reads one slot by position, as `slotContents` does.
  ///
  /// The tag and payload are reported only for a valid slot.
  ({bool valid, int? tag, DataType? data}) read(
      {required int set, required int way}) {
    final index = _slot(set, way);
    return _allocatedSlots.contains(index)
        ? (valid: true, tag: _tags[index], data: _payloads[index])
        : (valid: false, tag: null, data: null);
  }

  /// Invalidates one sidecar slot.
  void invalidate({required int set, required int way}) {
    final index = _slot(set, way);
    if (_allocatedSlots.remove(index)) {
      final key = (set, _tags[index]!);
      final ways = _waysByTag[key]!..remove(way);
      if (ways.isEmpty) {
        _waysByTag.remove(key);
      }
    }
  }

  /// Invalidates all sidecar slots.
  void invalidateAll() {
    _allocatedSlots.clear();
    _waysByTag.clear();
  }

  /// Restores an image with matching cache geometry.
  @override
  void load(SetAssociativeCacheSidecarImage<DataType> image) {
    if (image.setCount != setCount || image.wayCount != wayCount) {
      throw ArgumentError('Image geometry must match cache geometry.');
    }
    reset();
    for (final (index, tag) in image.tags.indexed) {
      if (tag != null) {
        _tags[index] = tag;
      }
      final payload = image.payloads[index];
      if (payload != null) {
        _payloads[index] = payload;
      }
    }
    _allocatedSlots.addAll(image.allocatedSlots);
    for (final index in _allocatedSlots) {
      (_waysByTag[(index ~/ wayCount, _tags[index]!)] ??= SplayTreeSet<int>())
          .add(index % wayCount);
    }
  }

  /// Clears all logical slots.
  void reset() {
    _tags.clear();
    _payloads.clear();
    invalidateAll();
  }

  int _slot(int set, int way) {
    if (set < 0 || set >= setCount || way < 0 || way >= wayCount) {
      throw RangeError('Set/way pair is outside cache geometry.');
    }
    return set * wayCount + way;
  }
}
