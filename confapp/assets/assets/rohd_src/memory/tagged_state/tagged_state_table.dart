// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_state_table.dart
// Fixed-latency direct-index tagged state with replaceable storage.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

SynchronousMemoryFunctor _selectTaggedStateMemoryFunctor(
  MemoryConfiguration? configuration, {
  required int dataWidth,
  required int capacity,
  required int readLatency,
  required SynchronousRamReadUnderWrite readUnderWrite,
}) {
  final request = SynchronousMemoryRequest(
    dataWidth: dataWidth,
    addrWidth: max(1, capacity.log2Ceil),
    entryCount: capacity,
    writePortCount: 1,
    readPortCount: 1,
    maskedWritePorts: const [false],
    readLatency: readLatency,
    readUnderWrite: readUnderWrite,
  );
  return resolveMemoryConfiguration(configuration).selectFunctor(request);
}

String _synchronousTaggedStateDefinitionName(
        int capacity,
        int dataWidth,
        int readLatency,
        TaggedStateCollisionPolicy collisionPolicy,
        SynchronousRamReadUnderWrite readUnderWrite,
        SynchronousMemoryFunctor memoryFunctor,
        Logic payload) =>
    'TaggedStateTable_C${capacity}_W${dataWidth}_L$readLatency'
    '_${collisionPolicy == TaggedStateCollisionPolicy.writeWins ? 'W' : 'R'}'
    '_U${readUnderWrite.name}_S${memoryFunctor.identity}_'
    '${payloadShapeIdentity(payload)}';

/// Stores directly indexed tagged state in a replaceable synchronous memory.
///
/// Payload storage has one write port and one fixed-latency read port, so the
/// same controller can use [synchronousRegisterFileFunctor] for small designs
/// or a 1R1W SRAM functor for larger designs. Allocation-valid bits remain
/// flop-based so releases, occupancy, and invalid-operation diagnostics do not
/// require an additional memory port.
///
/// An enabled, in-range lookup produces [lookupResponseValid] after
/// [readLatency] cycles. [lookupValid] reports whether the entry was allocated
/// when the lookup was accepted. Same-address read/write data follows
/// [readUnderWrite], and write-first storage also returns the post-update
/// allocation state. [invalidLookup] is aligned with the lookup request rather
/// than a response.
/// {@category Tagged Architecture}
class TaggedStateTable<LogicType extends Logic> extends Module {
  /// Number of directly indexed entries.
  final int capacity;

  /// Width required to represent every entry.
  final int tagWidth;

  /// Fixed request-to-response lookup latency.
  final int readLatency;

  /// Same-tag write/release behavior.
  final TaggedStateCollisionPolicy collisionPolicy;

  /// Selected payload-storage implementation.
  late final SynchronousMemoryFunctor memoryFunctor;

  /// Resolved payload-storage implementation and effective timing.
  late final SynchronousMemoryBinding memoryBinding;

  /// Required same-address read/write behavior.
  final SynchronousRamReadUnderWrite readUnderWrite;

  /// Stream updating or allocating tagged state.
  @protected
  late final ReadyValidInterface<Tagged<LogicType>> write;

  /// Stream releasing tagged state.
  @protected
  late final ReadyValidInterface<TagRelease> release;

  /// Payload returned for the accepted lookup.
  late final LogicType lookupData;

  /// High when a lookup response is present.
  Logic get lookupResponseValid => output('lookupResponseValid');

  /// High when the responding lookup selected allocated state.
  Logic get lookupValid => output('lookupValid');

  /// Number of allocated entries.
  Logic get allocatedCount => output('allocatedCount');

  /// Allocation-valid sidecar bitmap, indexed by tagged entry.
  Logic get allocatedTags => output('allocatedTags');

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

  /// High when an enabled lookup tag is outside the configured domain.
  Logic get invalidLookup => output('invalidLookup');

  /// Creates a fixed-latency direct-index tagged state table.
  TaggedStateTable({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Tagged<LogicType>> write,
    required ReadyValidInterface<TagRelease> release,
    required Logic lookupEnable,
    required Logic lookupTag,
    required this.capacity,
    this.readLatency = 1,
    this.collisionPolicy = TaggedStateCollisionPolicy.writeWins,
    SynchronousMemoryFunctor? memoryFunctor,
    MemoryConfiguration? memoryConfiguration,
    this.readUnderWrite = SynchronousRamReadUnderWrite.readFirst,
    super.name = 'tagged_state_table',
  })  : tagWidth = max(1, capacity.log2Ceil),
        super(
          definitionName: _synchronousTaggedStateDefinitionName(
            capacity,
            write.data.data.width,
            readLatency,
            collisionPolicy,
            readUnderWrite,
            memoryFunctor ??
                _selectTaggedStateMemoryFunctor(
                  memoryConfiguration,
                  dataWidth: write.data.data.width,
                  capacity: capacity,
                  readLatency: readLatency,
                  readUnderWrite: readUnderWrite,
                ),
            write.data.data,
          ),
        ) {
    this.memoryFunctor = memoryFunctor ??
        _selectTaggedStateMemoryFunctor(
          memoryConfiguration,
          dataWidth: write.data.data.width,
          capacity: capacity,
          readLatency: readLatency,
          readUnderWrite: readUnderWrite,
        );
    if (capacity < 1 || readLatency < 1) {
      throw ArgumentError('Capacity and readLatency must be positive.');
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
    final localLookupEnable = addInput('lookupEnable', lookupEnable);
    final localLookupTag =
        addInput('lookupTag', lookupTag, width: lookupTag.width);
    this.write = addPairInterface(write, PairRole.consumer,
        uniquify: (original) => 'write_$original');
    this.release = addPairInterface(release, PairRole.consumer,
        uniquify: (original) => 'release_$original');
    lookupData =
        addTypedPayloadOutput(this, 'lookupData', this.write.data.data);
    addOutput('lookupResponseValid');
    addOutput('lookupValid');
    final countWidth = max(1, (capacity + 1).log2Ceil);
    addOutput('allocatedCount', width: countWidth);
    addOutput('allocatedTags', width: capacity);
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

    Logic writeWasAllocated = Const(0);
    Logic releaseWasAllocated = Const(0);
    Logic lookupWasAllocated = Const(0);
    for (var index = capacity - 1; index >= 0; index--) {
      writeWasAllocated = mux(
          this.write.data.tag.eq(index), allocated[index], writeWasAllocated);
      releaseWasAllocated = mux(this.release.data.tag.eq(index),
          allocated[index], releaseWasAllocated);
      lookupWasAllocated =
          mux(localLookupTag.eq(index), allocated[index], lookupWasAllocated);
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
    invalidWrite <= writeAccepted & ~writeInRange;
    invalidRelease <= releaseAccepted & ~releaseInRange;
    doubleRelease <= releaseAccepted & releaseInRange & ~releaseWasAllocated;
    overwrite <= validWrite & writeWasAllocated;
    writeReleaseCollision <= collides;
    invalidLookup <= localLookupEnable & ~lookupInRange;

    final payloadWrite =
        DataPortInterface(this.write.data.data.width, tagWidth);
    payloadWrite.en <= validWrite;
    payloadWrite.addr <= this.write.data.tag;
    payloadWrite.data <= this.write.data.data;
    final payloadRead =
        SynchronousReadDataPortInterface(this.write.data.data.width, tagWidth);
    final lookupAccepted =
        (localLookupEnable & lookupInRange).named('${name}_lookup_accepted');
    payloadRead.en <= lookupAccepted;
    payloadRead.addr <= localLookupTag;
    memoryBinding = this.memoryFunctor(
      clk: localClk,
      reset: localReset,
      writePorts: [payloadWrite],
      readPorts: [payloadRead],
      entryCount: capacity,
      readLatency: readLatency,
      readUnderWrite: readUnderWrite,
      name: '${name}_payload',
    );
    final lookupWriteCollision =
        (lookupAccepted & validWrite & localLookupTag.eq(this.write.data.tag))
            .named('${name}_lookup_write_collision');
    final lookupReleaseCollision = (lookupAccepted &
            validRelease &
            localLookupTag.eq(this.release.data.tag))
        .named('${name}_lookup_release_collision');
    final allocatedAfterCollision = collisionPolicy ==
            TaggedStateCollisionPolicy.writeWins
        ? (lookupWasAllocated & ~lookupReleaseCollision) | lookupWriteCollision
        : (lookupWasAllocated | lookupWriteCollision) & ~lookupReleaseCollision;
    final lookupAllocationState = readUnderWrite ==
            SynchronousRamReadUnderWrite.writeFirst
        ? mux(lookupWriteCollision, allocatedAfterCollision, lookupWasAllocated)
        : lookupWasAllocated;
    var delayedAllocated = lookupAllocationState & lookupAccepted;
    for (var stage = 0; stage < readLatency; stage++) {
      delayedAllocated = flop(localClk, delayedAllocated, reset: localReset);
    }
    lookupResponseValid <= payloadRead.valid;
    lookupValid <= payloadRead.valid & delayedAllocated;
    lookupData <= payloadRead.data;

    final allocatedSum = allocated
        .map((entry) => entry.zeroExtend(countWidth))
        .reduce((left, right) => left + right)
        .named('${name}_allocated_sum');
    allocatedTags <= allocated.rconcat();
    allocatedCount <= allocatedSum;
    empty <= allocatedCount.eq(0);
    full <= allocatedCount.eq(capacity);

    final writeEntries = List.generate(
        capacity,
        (index) => (validWrite & this.write.data.tag.eq(index))
            .named('${name}_write_entry_$index'));
    final releaseEntries = List.generate(
        capacity,
        (index) => (validRelease & this.release.data.tag.eq(index))
            .named('${name}_release_entry_$index'));
    Sequential(localClk, reset: localReset, resetValues: {
      for (final entry in allocated) entry: 0,
    }, [
      for (var index = 0; index < capacity; index++)
        allocated[index] <
            (collisionPolicy == TaggedStateCollisionPolicy.writeWins
                ? (allocated[index] & ~releaseEntries[index]) |
                    writeEntries[index]
                : (allocated[index] | writeEntries[index]) &
                    ~releaseEntries[index]),
    ]);
  }
}
