// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_state_table_model.dart
// Independent logical model for direct-index tagged state.
//
// 2026 September 4
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/src/memory/state/logical_state_images.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';
import 'package:rohd_hcl/src/memory/tagged_state/combinational_tagged_state_table.dart';

/// One logical tagged-state write.
class TaggedStateModelWrite<DataType extends Object> {
  /// Destination transaction tag.
  final int tag;

  /// Replacement payload.
  final DataType data;

  /// Creates a logical tagged-state write.
  const TaggedStateModelWrite({required this.tag, required this.data});
}

/// Diagnostics produced by one tagged-state model cycle.
class TaggedStateModelCycleResult {
  /// Whether a write named a tag outside the table.
  final bool invalidWrite;

  /// Whether a release named a tag outside the table.
  final bool invalidRelease;

  /// Whether a valid tag released an unallocated entry.
  final bool doubleRelease;

  /// Whether a write replaced allocated state.
  final bool overwrite;

  /// Whether write and release targeted the same allocated entry.
  final bool writeReleaseCollision;

  /// Creates tagged-state cycle diagnostics.
  const TaggedStateModelCycleResult({
    required this.invalidWrite,
    required this.invalidRelease,
    required this.doubleRelease,
    required this.overwrite,
    required this.writeReleaseCollision,
  });
}

/// Independent software model of direct-index tagged state.
///
/// [applyCycle] reproduces [CombinationalTaggedStateTable]'s range checks,
/// overwrite reporting, double-release reporting, and same-tag collision
/// policy. The model stores only logical allocated payloads and applies equally
/// to flop-backed and synchronous-memory-backed hardware.
class TaggedStateTableModel<DataType extends Object>
    with SoftwareStateTransactionEndpoint<TaggedStateTableImage<DataType>> {
  /// Number of addressable transaction tags.
  final int capacity;

  /// Same-tag write/release behavior.
  final TaggedStateCollisionPolicy collisionPolicy;

  final Map<int, DataType> _entries = {};

  /// Creates an empty tagged-state model.
  TaggedStateTableModel({
    required this.capacity,
    this.collisionPolicy = TaggedStateCollisionPolicy.writeWins,
  }) {
    if (capacity <= 0) {
      throw ArgumentError.value(capacity, 'capacity', 'Must be positive.');
    }
  }

  /// Current immutable logical image.
  @override
  TaggedStateTableImage<DataType> get image => TaggedStateTableImage(
      Iterable.generate(capacity, (index) => _entries[index]));

  /// Number of allocated entries.
  int get allocatedCount => _entries.length;

  /// Whether no entries are allocated.
  bool get empty => allocatedCount == 0;

  /// Whether every entry is allocated.
  bool get full => allocatedCount == capacity;

  /// Returns the payload at [tag], or `null` for invalid or unallocated tags.
  DataType? lookup(int tag) =>
      tag >= 0 && tag < capacity ? _entries[tag] : null;

  /// Applies one hardware-equivalent cycle of optional write and release.
  TaggedStateModelCycleResult applyCycle({
    TaggedStateModelWrite<DataType>? write,
    int? releaseTag,
  }) {
    final validWrite = write != null && write.tag >= 0 && write.tag < capacity;
    final validReleaseTag =
        releaseTag != null && releaseTag >= 0 && releaseTag < capacity;
    final writeWasAllocated = validWrite && _entries[write.tag] != null;
    final releaseWasAllocated = validReleaseTag && _entries[releaseTag] != null;
    final validRelease = validReleaseTag && releaseWasAllocated;
    final collision = validWrite && validRelease && write.tag == releaseTag;

    if (validWrite) {
      _entries[write.tag] = write.data;
    }
    if (validRelease &&
        (!collision ||
            collisionPolicy == TaggedStateCollisionPolicy.releaseWins)) {
      _entries.remove(releaseTag);
    }

    return TaggedStateModelCycleResult(
      invalidWrite: write != null && !validWrite,
      invalidRelease: releaseTag != null && !validReleaseTag,
      doubleRelease:
          releaseTag != null && validReleaseTag && !releaseWasAllocated,
      overwrite: validWrite && writeWasAllocated,
      writeReleaseCollision: collision,
    );
  }

  /// Clears all logical allocations.
  void reset() {
    _entries.clear();
  }

  /// Replaces model state from a compatible logical image.
  @override
  void load(TaggedStateTableImage<DataType> image) {
    if (image.capacity != capacity) {
      throw ArgumentError.value(
          image.capacity, 'image', 'Must match capacity $capacity.');
    }
    _entries
      ..clear()
      ..addEntries([
        for (final (index, entry) in image.entries.indexed)
          if (entry != null) MapEntry(index, entry),
      ]);
  }
}

/// Software tagged-state model exposing payload and validity sidecar regions.
///
/// The cycle behavior delegates to [TaggedStateTableModel], while snapshots
/// use [TaggedStatePayloadSidecarImage] so payload and allocation state remain
/// independently represented.
class TaggedStatePayloadSidecarModel<DataType extends Object>
    with
        SoftwareStateTransactionEndpoint<
            TaggedStatePayloadSidecarImage<DataType>> {
  /// Underlying logical tagged-state behavior.
  final TaggedStateTableModel<DataType> _table;

  /// Creates an empty payload/sidecar tagged-state model.
  TaggedStatePayloadSidecarModel({
    required int capacity,
    TaggedStateCollisionPolicy collisionPolicy =
        TaggedStateCollisionPolicy.writeWins,
  }) : _table = TaggedStateTableModel(
          capacity: capacity,
          collisionPolicy: collisionPolicy,
        );

  /// Current payload and allocation-sidecar image.
  @override
  TaggedStatePayloadSidecarImage<DataType> get image =>
      TaggedStatePayloadSidecarImage(
        payloads: _table.image.entries,
        allocatedTags: _table.image.allocatedTags,
      );

  /// Applies one logical write/release cycle.
  TaggedStateModelCycleResult applyCycle({
    TaggedStateModelWrite<DataType>? write,
    int? releaseTag,
  }) =>
      _table.applyCycle(write: write, releaseTag: releaseTag);

  /// Replaces state from a validated payload/sidecar image.
  @override
  void load(TaggedStatePayloadSidecarImage<DataType> image) {
    _table.load(
      TaggedStateTableImage(
        List<DataType?>.generate(
          image.capacity,
          (index) => image.allocatedTags.contains(index)
              ? image.payloads[index]
              : null,
        ),
      ),
    );
  }
}
