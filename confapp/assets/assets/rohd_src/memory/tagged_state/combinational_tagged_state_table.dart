// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// combinational_tagged_state_table.dart
// Direct-index storage for bounded tagged state.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

String _taggedStateDefinitionName(int capacity, int dataWidth,
        TaggedStateCollisionPolicy collisionPolicy, Logic payload) =>
    'TaggedStateTable_C${capacity}_W${dataWidth}_'
    '${collisionPolicy == TaggedStateCollisionPolicy.writeWins ? 'W' : 'R'}_'
    '${payloadShapeIdentity(payload)}';

/// Resolves a same-tag write and release accepted in the same cycle.
enum TaggedStateCollisionPolicy {
  /// The write leaves the entry allocated with its new data.
  writeWins,

  /// The release leaves the entry unallocated.
  releaseWins,
}

/// Stores state directly at a bounded transaction tag in flops.
///
/// Accepted writes set an entry valid and replace its data. Accepted releases
/// clear validity. Invalid tags are consumed and reported. Lookup is
/// combinational and does not require associative comparison. Use
/// [TaggedStateTable] when payload storage must bind to a
/// synchronous SRAM.
/// {@category Tagged Architecture}
class CombinationalTaggedStateTable<LogicType extends Logic> extends Module {
  /// Number of directly indexed entries.
  final int capacity;

  /// Width required to represent every entry.
  final int tagWidth;

  /// Same-tag write/release behavior.
  final TaggedStateCollisionPolicy collisionPolicy;

  /// Stream updating or allocating tagged state.
  late final ReadyValidInterface<Tagged<LogicType>> write;

  /// Stream releasing tagged state.
  late final ReadyValidInterface<TagRelease> release;

  /// State selected by the lookup tag.
  late final LogicType lookupData;

  /// High when the lookup tag selects an allocated entry.
  Logic get lookupValid => output('lookupValid');

  /// Number of allocated entries.
  Logic get allocatedCount => output('allocatedCount');

  /// High when no entry is allocated.
  Logic get empty => output('empty');

  /// High when every entry is allocated.
  Logic get full => output('full');

  /// High when an accepted write tag is outside the configured domain.
  Logic get invalidWrite => output('invalidWrite');

  /// High when an accepted release tag is outside the configured domain.
  Logic get invalidRelease => output('invalidRelease');

  /// High when an accepted release selects an unallocated entry.
  Logic get doubleRelease => output('doubleRelease');

  /// High when an accepted write replaces allocated state.
  Logic get overwrite => output('overwrite');

  /// High when write and release accept the same valid tag.
  Logic get writeReleaseCollision => output('writeReleaseCollision');

  /// High when the lookup tag is outside the configured domain.
  Logic get invalidLookup => output('invalidLookup');

  /// Creates a direct-index tagged state table.
  CombinationalTaggedStateTable({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Tagged<LogicType>> write,
    required ReadyValidInterface<TagRelease> release,
    required Logic lookupTag,
    required this.capacity,
    this.collisionPolicy = TaggedStateCollisionPolicy.writeWins,
    super.name = 'combinational_tagged_state_table',
  })  : tagWidth = max(1, capacity.log2Ceil),
        super(
          definitionName: _taggedStateDefinitionName(capacity,
              write.data.data.width, collisionPolicy, write.data.data),
        ) {
    if (capacity < 1) {
      throw ArgumentError.value(capacity, 'capacity', 'Must be positive.');
    }
    if (write.data.tag.width != tagWidth ||
        release.data.tag.width != tagWidth ||
        lookupTag.width != tagWidth) {
      throw ArgumentError(
          'Write, release, and lookup tags must all be $tagWidth bits wide.');
    }
    write.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    release.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localLookupTag =
        addInput('lookupTag', lookupTag, width: lookupTag.width);
    this.write = addPairInterface(write, PairRole.consumer,
        uniquify: (original) => 'write_$original');
    this.release = addPairInterface(release, PairRole.consumer,
        uniquify: (original) => 'release_$original');
    lookupData =
        addTypedPayloadOutput(this, 'lookupData', this.write.data.data);
    addOutput('lookupValid');
    final countWidth = max(1, (capacity + 1).log2Ceil);
    addOutput('allocatedCount', width: countWidth);
    addOutput('empty');
    addOutput('full');
    addOutput('invalidWrite');
    addOutput('invalidRelease');
    addOutput('doubleRelease');
    addOutput('overwrite');
    addOutput('writeReleaseCollision');
    addOutput('invalidLookup');

    this.write.ready <= Const(1);
    this.release.ready <= Const(1);
    final writeAccepted = this.write.accepted.named('${name}_write_accepted');
    final releaseAccepted =
        this.release.accepted.named('${name}_release_accepted');
    final capacityFillsTagSpace = capacity == (1 << tagWidth);
    final writeInRange = capacityFillsTagSpace
        ? Const(1)
        : this
            .write
            .data
            .tag
            .lt(Const(capacity, width: tagWidth))
            .named('${name}_write_in_range');
    final releaseInRange = capacityFillsTagSpace
        ? Const(1)
        : this
            .release
            .data
            .tag
            .lt(Const(capacity, width: tagWidth))
            .named('${name}_release_in_range');
    final lookupInRange = capacityFillsTagSpace
        ? Const(1)
        : localLookupTag
            .lt(Const(capacity, width: tagWidth))
            .named('${name}_lookup_in_range');
    final allocated = List.generate(
        capacity, (index) => Logic(name: '${name}_allocated_$index'));
    final stored = List.generate(
        capacity,
        (index) =>
            this.write.data.data.cloneTyped(name: '${name}_state_$index'));

    Logic writeWasAllocated = Const(0);
    Logic releaseWasAllocated = Const(0);
    Logic selectedValid = Const(0);
    Logic selectedData = Const(0, width: this.write.data.data.width);
    for (var index = capacity - 1; index >= 0; index--) {
      writeWasAllocated = mux(
          this.write.data.tag.eq(index), allocated[index], writeWasAllocated);
      releaseWasAllocated = mux(this.release.data.tag.eq(index),
          allocated[index], releaseWasAllocated);
      selectedValid =
          mux(localLookupTag.eq(index), allocated[index], selectedValid);
      selectedData = mux(localLookupTag.eq(index), stored[index], selectedData);
    }

    final validWrite =
        (writeAccepted & writeInRange).named('${name}_valid_write');
    final validRelease =
        (releaseAccepted & releaseInRange & releaseWasAllocated)
            .named('${name}_valid_release');
    final collides = (validWrite &
            validRelease &
            this.write.data.tag.eq(this.release.data.tag))
        .named('${name}_write_release_collision');
    final writeEntries = List.generate(
        capacity,
        (index) => (validWrite & this.write.data.tag.eq(index))
            .named('${name}_write_entry_$index'));
    final releaseEntries = List.generate(
        capacity,
        (index) => (validRelease & this.release.data.tag.eq(index))
            .named('${name}_release_entry_$index'));
    invalidWrite <= writeAccepted & ~writeInRange;
    invalidRelease <= releaseAccepted & ~releaseInRange;
    doubleRelease <= releaseAccepted & releaseInRange & ~releaseWasAllocated;
    overwrite <= validWrite & writeWasAllocated;
    writeReleaseCollision <= collides;
    invalidLookup <= ~lookupInRange;
    lookupValid <= lookupInRange & selectedValid;
    lookupData <= selectedData;

    final allocatedSum = allocated
        .map((entry) => entry.zeroExtend(countWidth))
        .reduce((left, right) => left + right)
        .named('${name}_allocated_sum');
    allocatedCount <= allocatedSum;
    empty <= allocatedSum.eq(0);
    full <= allocatedSum.eq(capacity);

    Sequential(localClk, reset: localReset, resetValues: {
      for (final valid in allocated) valid: 0,
      for (final entry in stored) entry: 0,
    }, [
      for (var index = 0; index < capacity; index++) ...[
        If(writeEntries[index], then: [stored[index] < this.write.data.data]),
        allocated[index] <
            (collisionPolicy == TaggedStateCollisionPolicy.writeWins
                ? (allocated[index] & ~releaseEntries[index]) |
                    writeEntries[index]
                : (allocated[index] | writeEntries[index]) &
                    ~releaseEntries[index]),
      ]
    ]);
  }
}
