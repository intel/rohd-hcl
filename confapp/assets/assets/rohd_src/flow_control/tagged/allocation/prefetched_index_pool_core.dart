// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// prefetched_index_pool_core.dart
// Protocol-neutral restorable free-index pool with a prefetched memory ring.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/memory/access/memory_read_response_buffer.dart';
import 'package:rohd_hcl/src/memory/access/outstanding_request_limiter.dart';
import 'package:rohd_hcl/src/memory/contracts/memory.dart';
import 'package:rohd_hcl/src/memory/contracts/memory_backing.dart';
import 'package:rohd_hcl/src/memory/contracts/synchronous_memory.dart';

SynchronousMemoryFunctor _selectRingMemoryFunctor(
  MemoryConfiguration? configuration, {
  required int capacity,
  required int indexWidth,
  required int memoryReadLatency,
}) {
  final request = SynchronousMemoryRequest(
    dataWidth: indexWidth,
    addrWidth: indexWidth,
    entryCount: capacity,
    writePortCount: 1,
    readPortCount: 1,
    maskedWritePorts: const [false],
    readLatency: memoryReadLatency,
    readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
  );
  return resolveMemoryConfiguration(configuration).selectFunctor(request);
}

/// Owns free indices in flops and offers them from a prefetched memory ring.
///
/// The allocated bitmap is held in flops. Free indices wait in a FIFO ring
/// backed by [memoryFunctor], which must provide read-first behavior. Up to
/// [prefetchDepth] indices are read ahead, buffered or in flight, to hide
/// [memoryReadLatency].
///
/// `allocate` takes [allocatedIndex] only while [allocationValid] is high,
/// and marks that index allocated. An offered index is held unchanged until
/// it is taken. [allocationValid] does not depend on `allocate`; a taken
/// index frees its prefetch slot for a read issued in the same cycle.
///
/// Each entry of `releases` returns the matching entry of `releaseIndices`
/// and is taken only while [canRelease] is high. [canRelease] is shared by
/// all lanes, does not depend on the offers, and is high only while every
/// lane could be staged at once. Lanes are applied in ascending order on one
/// edge, so a duplicate index is a double release on the higher lane. An
/// out-of-range or already available index is reported and dropped. A taken
/// release clears its ownership bit on that edge; the index then drains from
/// a staging queue into the ring, one per cycle, before it is offered again.
/// Releases are applied before an allocation taken on the same edge.
///
/// While `quiesce` is high no further index is read ahead. [quiesced] rises
/// once every prefetched index has been taken and every staged release has
/// drained. `restore` is taken only while [canRestore] is high, which
/// requires [quiesced] and no offered release: [canRestore] depends
/// combinationally on `quiesce` and on every release action. A taken restore
/// replaces the bitmap with `restoreMask`, discards prefetch state, and
/// rebuilds the ring.
///
/// Synchronous `reset` loads the bitmap from the initially available indices
/// and rebuilds the ring. A rebuild scans one index per cycle with
/// [rebuilding] high; during it no index is offered and no release or
/// restore is taken.
/// {@category Flow Control}
class PrefetchedIndexPool extends Module {
  /// Number of managed indices.
  final int capacity;

  /// Width required to represent every managed index.
  final int indexWidth;

  /// Number of ordered release lanes.
  final int releaseLaneCount;

  /// Maximum buffered or outstanding synchronous-memory reads.
  final int prefetchDepth;

  /// Capacity of the multi-release staging queue.
  final int releaseBufferDepth;

  /// Fixed request-to-response memory latency.
  final int memoryReadLatency;

  /// Backing implementation for the free-index ring.
  late final SynchronousMemoryFunctor memoryFunctor;

  /// Resolved free-ring storage implementation and effective timing.
  late final SynchronousMemoryBinding memoryBinding;

  /// High while [allocatedIndex] offers a free index.
  Logic get allocationValid => output('allocationValid');

  /// Offered free index, meaningful while [allocationValid] is high.
  Logic get allocatedIndex => output('allocatedIndex');

  /// High while [allocationValid] is high and `allocate` is low.
  Logic get allocationRetained => output('allocationRetained');

  /// High when every release lane can be taken.
  Logic get canRelease => output('canRelease');

  /// High when a restore can be taken.
  Logic get canRestore => output('canRestore');

  /// One bit per currently allocated index.
  Logic get allocatedMask => output('allocatedMask');

  /// Ownership after this cycle's releases, or the mask of a taken restore.
  Logic get allocatedMaskAfterReleases => output('allocatedMaskAfterReleases');

  /// Ownership after this cycle's releases and allocation, or the mask of a
  /// taken restore.
  Logic get allocatedMaskAfterAllocation =>
      output('allocatedMaskAfterAllocation');

  /// Number of currently allocated indices.
  Logic get allocatedCount => output('allocatedCount');

  /// Number of indices that are not allocated.
  Logic get availableCount => output('availableCount');

  /// High when every index is allocated and no rebuild is running.
  Logic get exhausted => output('exhausted');

  /// High when `quiesce` holds and no prefetched index or release remains.
  Logic get quiesced => output('quiesced');

  /// One bit per taken release outside the configured domain.
  Logic get invalidReleases => output('invalidReleases');

  /// One bit per taken release of an already available index.
  Logic get doubleReleases => output('doubleReleases');

  /// High while reset or restore rebuilds the free-index ring.
  Logic get rebuilding => output('rebuilding');

  /// Number of taken releases waiting for a ring write.
  Logic get bufferedReleaseCount => output('bufferedReleaseCount');

  /// Number of free indices currently stored in the memory ring.
  Logic get backingCount => output('backingCount');

  /// Number of raw reads awaiting a memory response.
  Logic get outstandingReads => output('outstandingReads');

  /// High when a stale response arrives after restore flushes read ownership.
  Logic get staleResponse => output('staleResponse');

  /// Creates a restorable prefetched index pool driven by explicit actions.
  ///
  /// [initiallyAvailableIndices] defaults to every index.
  PrefetchedIndexPool(
      {required Logic clk,
      required Logic reset,
      required Logic quiesce,
      required Logic allocate,
      required List<Logic> releases,
      required List<Logic> releaseIndices,
      required Logic restore,
      required Logic restoreMask,
      required this.capacity,
      SynchronousMemoryFunctor? memoryFunctor,
      MemoryConfiguration? memoryConfiguration,
      this.memoryReadLatency = 1,
      this.prefetchDepth = 2,
      int? releaseBufferDepth,
      List<int>? initiallyAvailableIndices,
      super.name = 'prefetched_index_pool'})
      : indexWidth = max(1, capacity.log2Ceil),
        releaseLaneCount = releases.length,
        releaseBufferDepth = releaseBufferDepth ?? max(2, releases.length * 2),
        super(
            definitionName: 'PrefetchedIndexPool_C${capacity}_'
                'R${releases.length}_L${memoryReadLatency}_P${prefetchDepth}_'
                'B${releaseBufferDepth ?? max(2, releases.length * 2)}_'
                'I${initiallyAvailableIndices?.join('_') ?? 'all'}_'
                'S${(memoryFunctor ?? _selectRingMemoryFunctor(
                      memoryConfiguration,
                      capacity: capacity,
                      indexWidth: max(1, capacity.log2Ceil),
                      memoryReadLatency: memoryReadLatency,
                    )).identity}') {
    this.memoryFunctor = memoryFunctor ??
        _selectRingMemoryFunctor(
          memoryConfiguration,
          capacity: capacity,
          indexWidth: indexWidth,
          memoryReadLatency: memoryReadLatency,
        );
    if (capacity < 1 ||
        releaseLaneCount < 1 ||
        memoryReadLatency < 1 ||
        prefetchDepth < 1 ||
        prefetchDepth > capacity ||
        this.releaseBufferDepth < releaseLaneCount) {
      throw ArgumentError(
          'Capacity, release lanes, prefetch depth, and release buffering '
          'must be valid.');
    }
    if (releaseIndices.length != releaseLaneCount ||
        releaseIndices.any((index) => index.width != indexWidth) ||
        restoreMask.width != capacity) {
      throw ArgumentError(
          'Release indices and the restore mask must match capacity.');
    }
    final initialAvailability = initiallyAvailableIndices ??
        List<int>.generate(capacity, (index) => index);
    if (initialAvailability.toSet().length != initialAvailability.length ||
        initialAvailability.any((index) => index < 0 || index >= capacity)) {
      throw ArgumentError.value(
          initiallyAvailableIndices,
          'initiallyAvailableIndices',
          'Must contain unique indices in the configured capacity.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localQuiesce = addInput('quiesce', quiesce);
    final localAllocate = addInput('allocate', allocate);
    final localReleases = [
      for (var lane = 0; lane < releaseLaneCount; lane++)
        addInput('release_$lane', releases[lane])
    ];
    final localReleaseIndices = [
      for (var lane = 0; lane < releaseLaneCount; lane++)
        addInput('releaseIndex_$lane', releaseIndices[lane], width: indexWidth)
    ];
    final localRestore = addInput('restore', restore);
    final localRestoreMask =
        addInput('restoreMask', restoreMask, width: capacity);

    final allocated = [
      for (var index = 0; index < capacity; index++)
        Logic(name: '${name}_allocated_$index')
    ];
    final rebuildingState = Logic(name: '${name}_rebuilding');
    final rebuildScan = Logic(name: '${name}_rebuild_scan', width: indexWidth);
    final rebuildWritePointer =
        Logic(name: '${name}_rebuild_write_pointer', width: indexWidth);
    final countWidth = max(1, (capacity + 1).log2Ceil);
    final rebuildFreeCount =
        Logic(name: '${name}_rebuild_free_count', width: countWidth);
    final readPointer = Logic(name: '${name}_read_pointer', width: indexWidth);
    final writePointer =
        Logic(name: '${name}_write_pointer', width: indexWidth);
    final backingCountState =
        Logic(name: '${name}_backing_count', width: countWidth);
    final releaseCountWidth = max(1, (this.releaseBufferDepth + 1).log2Ceil);
    final releaseCount =
        Logic(name: '${name}_release_count', width: releaseCountWidth);
    final releaseEntries = [
      for (var index = 0; index < this.releaseBufferDepth; index++)
        Logic(name: '${name}_release_entry_$index', width: indexWidth)
    ];

    final storageReset = Logic(name: '${name}_storage_reset');
    final write = DataPortInterface(indexWidth, indexWidth);
    final read = SynchronousReadDataPortInterface(indexWidth, indexWidth);
    final responseOutput = ReadyAndValidInterface(
        Logic(name: '${name}_prefetched_index', width: indexWidth));
    final restoreCondition = addOutput('canRestore');
    final acceptedRestore =
        (localRestore & restoreCondition).named('${name}_restore_accepted');
    storageReset <= localReset | acceptedRestore;
    final safeResponseValid = Logic(name: '${name}_safe_response_valid');
    final responseBuffer = MemoryReadResponseBuffer<Logic>(
        clk: localClk,
        reset: storageReset,
        responseValid: safeResponseValid,
        responseData: read.data,
        downstream: responseOutput,
        depth: prefetchDepth,
        name: '${name}_prefetch');
    addOutput('allocationValid') <= responseOutput.valid;
    addOutput('allocatedIndex', width: indexWidth) <= responseOutput.data;
    responseOutput.ready <= localAllocate;

    final readRequested = Logic(name: '${name}_read_requested');
    final readLimiter = OutstandingRequestLimiter(
        clk: localClk,
        reset: storageReset,
        requestRequested: readRequested,
        responseValid: read.valid,
        maximumOutstanding: prefetchDepth,
        name: '${name}_read_limiter');
    safeResponseValid <= read.valid & ~readLimiter.unexpectedResponse;
    final bufferedOrOutstanding =
        responseBuffer.occupancy.zeroExtend(countWidth) +
            readLimiter.outstanding.zeroExtend(countWidth);
    final allocationAccepted = (localAllocate & responseOutput.valid)
        .named('${name}_allocation_accepted');
    final canReserveResponse =
        bufferedOrOutstanding.lt(prefetchDepth) | allocationAccepted;
    readRequested <=
        ~rebuildingState &
            ~localQuiesce &
            backingCountState.neq(0) &
            canReserveResponse;
    final readIssue = readLimiter.requestIssued;
    read.en <= readIssue;
    read.addr <= readPointer;

    final countAfterDrain =
        releaseCount - releaseCount.neq(0).zeroExtend(releaseCountWidth);
    final canAcceptReleaseBundle = ~rebuildingState &
        countAfterDrain.lte(this.releaseBufferDepth - releaseLaneCount);
    addOutput('canRelease') <= canAcceptReleaseBundle;
    final capacityFillsIndexSpace = capacity == (1 << indexWidth);
    final releaseInRange = [
      for (var lane = 0; lane < releaseLaneCount; lane++)
        if (capacityFillsIndexSpace)
          Const(1)
        else
          localReleaseIndices[lane].lt(Const(capacity, width: indexWidth))
    ];
    var ownershipAfterReleases = List<Logic>.of(allocated);
    final validReleases = <Logic>[];
    final invalidReleaseBits = <Logic>[];
    final doubleReleaseBits = <Logic>[];
    for (var lane = 0; lane < releaseLaneCount; lane++) {
      Logic wasAllocated = Const(0);
      for (var index = capacity - 1; index >= 0; index--) {
        wasAllocated = mux(localReleaseIndices[lane].eq(index),
            ownershipAfterReleases[index], wasAllocated);
      }
      final accepted = (canRelease & localReleases[lane])
          .named('${name}_release_${lane}_accepted');
      final valid = accepted & releaseInRange[lane] & wasAllocated;
      validReleases.add(valid);
      invalidReleaseBits.add(accepted & ~releaseInRange[lane]);
      doubleReleaseBits.add(accepted & releaseInRange[lane] & ~wasAllocated);
      ownershipAfterReleases = [
        for (var index = 0; index < capacity; index++)
          ownershipAfterReleases[index] &
              ~(valid & localReleaseIndices[lane].eq(index))
      ];
    }
    final releasePrefixCounts = <Logic>[];
    Logic acceptedReleaseCount = Const(0, width: releaseCountWidth);
    for (var lane = 0; lane < releaseLaneCount; lane++) {
      releasePrefixCounts.add(acceptedReleaseCount);
      acceptedReleaseCount = acceptedReleaseCount +
          validReleases[lane].zeroExtend(releaseCountWidth);
    }
    final drainRelease = ~rebuildingState & releaseCount.neq(0);
    final releaseHead = releaseEntries.first;
    final queueBaseCount =
        releaseCount - drainRelease.zeroExtend(releaseCountWidth);
    final nextReleaseEntries = <Logic>[];
    for (var position = 0; position < this.releaseBufferDepth; position++) {
      var nextValue = position + 1 < this.releaseBufferDepth
          ? mux(drainRelease, releaseEntries[position + 1],
              releaseEntries[position])
          : mux(drainRelease, Const(0, width: indexWidth),
              releaseEntries[position]);
      for (var lane = 0; lane < releaseLaneCount; lane++) {
        final destination = queueBaseCount + releasePrefixCounts[lane];
        nextValue = mux(validReleases[lane] & destination.eq(position),
            localReleaseIndices[lane], nextValue);
      }
      nextReleaseEntries.add(nextValue);
    }
    final nextReleaseCount = queueBaseCount + acceptedReleaseCount;

    final rebuildingLast = rebuildScan.eq(capacity - 1);
    var rebuildEntryAllocated = allocated.last;
    for (var index = capacity - 2; index >= 0; index--) {
      rebuildEntryAllocated =
          mux(rebuildScan.eq(index), allocated[index], rebuildEntryAllocated);
    }
    final rebuildWrite = rebuildingState & ~rebuildEntryAllocated;
    write.en <= rebuildWrite | drainRelease;
    write.addr <= mux(rebuildingState, rebuildWritePointer, writePointer);
    write.data <= mux(rebuildingState, rebuildScan, releaseHead);
    memoryBinding = this.memoryFunctor(
        clk: localClk,
        reset: localReset,
        writePorts: [write],
        readPorts: [read],
        entryCount: capacity,
        readLatency: memoryReadLatency,
        readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
        name: '${name}_ring');

    Logic incrementWithWrap(Logic pointer, Logic enable, String signalName) =>
        mux(
                enable,
                mux(pointer.eq(capacity - 1), Const(0, width: indexWidth),
                    pointer + 1),
                pointer)
            .named(signalName);
    final nextReadPointer =
        incrementWithWrap(readPointer, readIssue, '${name}_next_read_pointer');
    final nextWritePointer = incrementWithWrap(
        writePointer, drainRelease, '${name}_next_write_pointer');
    final nextRebuildWritePointer = incrementWithWrap(rebuildWritePointer,
        rebuildWrite, '${name}_next_rebuild_write_pointer');
    final rebuildFreeCountAfterWrite =
        rebuildFreeCount + rebuildWrite.zeroExtend(countWidth);

    final allocatedAfterRelease = ownershipAfterReleases;
    final allocatedAfterAllocation = [
      for (var index = 0; index < capacity; index++)
        allocatedAfterRelease[index] |
            (allocationAccepted & responseOutput.data.eq(index))
    ];
    final currentAllocatedMask = allocated.rconcat();
    final ownershipAfterReleaseMask = allocatedAfterRelease.rconcat();
    final ownershipAfterAllocationMask = allocatedAfterAllocation.rconcat();
    addOutput('allocatedMaskAfterReleases', width: capacity) <=
        mux(acceptedRestore, localRestoreMask, ownershipAfterReleaseMask);
    addOutput('allocatedMaskAfterAllocation', width: capacity) <=
        mux(acceptedRestore, localRestoreMask, ownershipAfterAllocationMask);

    final releaseOffered = localReleases.reduce((left, right) => left | right);
    final isQuiesced = localQuiesce &
        ~rebuildingState &
        responseBuffer.occupancy.eq(0) &
        readLimiter.outstanding.eq(0) &
        releaseCount.eq(0);
    restoreCondition <= isQuiesced & ~releaseOffered;

    addOutput('allocatedMask', width: capacity) <= currentAllocatedMask;
    addOutput('allocatedCount', width: countWidth);
    addOutput('availableCount', width: countWidth);
    addOutput('exhausted');
    addOutput('quiesced') <= isQuiesced;
    addOutput('allocationRetained') <=
        responseOutput.valid & ~responseOutput.ready;
    addOutput('invalidReleases', width: releaseLaneCount) <=
        invalidReleaseBits.rconcat();
    addOutput('doubleReleases', width: releaseLaneCount) <=
        doubleReleaseBits.rconcat();
    addOutput('rebuilding') <= rebuildingState;
    addOutput('bufferedReleaseCount', width: releaseCountWidth) <= releaseCount;
    addOutput('backingCount', width: countWidth) <= backingCountState;
    addOutput('outstandingReads', width: readLimiter.outstanding.width) <=
        readLimiter.outstanding;
    addOutput('staleResponse') <= readLimiter.unexpectedResponse;
    final allocatedSum = allocated
        .map((bit) => bit.zeroExtend(countWidth))
        .reduce((left, right) => left + right);
    allocatedCount <= allocatedSum;
    availableCount <= Const(capacity, width: countWidth) - allocatedSum;
    exhausted <= ~rebuildingState & allocatedSum.eq(capacity);

    Sequential(localClk, reset: localReset, resetValues: {
      for (var index = 0; index < capacity; index++)
        allocated[index]: initialAvailability.contains(index) ? 0 : 1,
      rebuildingState: 1,
      rebuildScan: 0,
      rebuildWritePointer: 0,
      rebuildFreeCount: 0,
      readPointer: 0,
      writePointer: 0,
      backingCountState: 0,
      releaseCount: 0,
      for (final entry in releaseEntries) entry: 0
    }, [
      If(acceptedRestore, then: [
        for (var index = 0; index < capacity; index++)
          allocated[index] < localRestoreMask[index],
        rebuildingState < 1,
        rebuildScan < 0,
        rebuildWritePointer < 0,
        rebuildFreeCount < 0,
        readPointer < 0,
        writePointer < 0,
        backingCountState < 0,
        releaseCount < 0
      ], orElse: [
        If(rebuildingState, then: [
          rebuildScan <
              incrementWithWrap(
                  rebuildScan, Const(1), '${name}_next_rebuild_scan'),
          rebuildWritePointer < nextRebuildWritePointer,
          rebuildFreeCount < rebuildFreeCountAfterWrite,
          If(rebuildingLast, then: [
            rebuildingState < 0,
            readPointer < 0,
            writePointer < nextRebuildWritePointer,
            backingCountState < rebuildFreeCountAfterWrite
          ])
        ], orElse: [
          for (var index = 0; index < capacity; index++)
            allocated[index] < allocatedAfterAllocation[index],
          readPointer < nextReadPointer,
          writePointer < nextWritePointer,
          If(readIssue & ~drainRelease,
              then: [backingCountState < backingCountState - 1]),
          If(~readIssue & drainRelease,
              then: [backingCountState < backingCountState + 1]),
          releaseCount < nextReleaseCount,
          for (var index = 0; index < this.releaseBufferDepth; index++)
            releaseEntries[index] < nextReleaseEntries[index]
        ])
      ])
    ]);
  }
}
