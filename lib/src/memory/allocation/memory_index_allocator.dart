// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_index_allocator.dart
// Free-index allocation with a prefetched head and synchronous backing store.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

SynchronousMemoryFunctor _selectIndexAllocatorMemoryFunctor(
  MemoryConfiguration? configuration, {
  required int indexWidth,
  required int capacity,
  required int readLatency,
  required SynchronousRamReadUnderWrite readUnderWrite,
}) {
  final request = SynchronousMemoryRequest(
    dataWidth: indexWidth,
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

/// Protocol-neutral linked-free-list index allocator core.
///
/// The current free-list head and tail remain in flops. An accepted allocation
/// takes the prefetched head immediately; when further entries remain, the
/// core reads the next index from [memoryFunctor] before offering another
/// allocation. Reset initializes the free list one entry per cycle.
/// [ReadyValidMemoryIndexAllocator] is the ready/valid shell.
/// {@category Memory}
class MemoryIndexAllocator extends Module implements IndexAllocator {
  @override
  final int capacity;

  @override
  final int indexWidth;

  /// Backing implementation for linked-list next pointers.
  late final SynchronousMemoryFunctor memoryFunctor;

  /// Resolved free-list storage implementation and effective timing.
  late final SynchronousMemoryBinding memoryBinding;

  /// Collision behavior requested from the free-list backing memory.
  final SynchronousRamReadUnderWrite readUnderWrite;

  /// Fixed latency of a free-list next-pointer read.
  final int memoryReadLatency;

  @override
  Logic get canAllocate => output('canAllocate');

  @override
  Logic get allocatedIndex => output('allocatedIndex');

  @override
  Logic get allocateAccepted => output('allocateAccepted');

  @override
  Logic get canRelease => output('canRelease');

  @override
  Logic get releaseAccepted => output('releaseAccepted');

  @override
  Logic get availableCount => output('availableCount');

  @override
  Logic get initializing => output('initializing');

  @override
  Logic get exhausted => output('exhausted');

  /// Creates a synchronous-memory-backed index allocator core.
  MemoryIndexAllocator({
    required Logic clk,
    required Logic reset,
    required Logic allocate,
    required Logic release,
    required Logic releaseIndex,
    required this.capacity,
    SynchronousMemoryFunctor? memoryFunctor,
    MemoryConfiguration? memoryConfiguration,
    this.readUnderWrite = SynchronousRamReadUnderWrite.readFirst,
    this.memoryReadLatency = 1,
    super.name = 'memory_index_allocator',
  })  : indexWidth = max(1, capacity.log2Ceil),
        super(
          definitionName: 'MemoryIndexAllocator_C${capacity}_'
              'L${memoryReadLatency}_U${readUnderWrite.name}_'
              'S${_memoryIndexAllocatorIdentity(
            memoryFunctor,
            memoryConfiguration,
            capacity,
            memoryReadLatency,
            readUnderWrite,
          )}',
        ) {
    if (capacity < 1 || memoryReadLatency < 1) {
      throw ArgumentError('capacity and memoryReadLatency must be positive.');
    }
    if (releaseIndex.width != indexWidth) {
      throw ArgumentError('Release indices must be $indexWidth bits wide.');
    }
    this.memoryFunctor = memoryFunctor ??
        _selectIndexAllocatorMemoryFunctor(
          memoryConfiguration,
          indexWidth: indexWidth,
          capacity: capacity,
          readLatency: memoryReadLatency,
          readUnderWrite: readUnderWrite,
        );

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localAllocate = addInput('allocate', allocate);
    final localRelease = addInput('releaseOffer', release);
    final localReleaseIndex =
        addInput('releaseIndex', releaseIndex, width: indexWidth);
    final countWidth = max(1, (capacity + 1).log2Ceil);
    final initialized = Logic(name: '${name}_initialized');
    final initIndex = Logic(name: '${name}_init_index', width: indexWidth);
    final head = Logic(name: '${name}_head', width: indexWidth);
    final tail = Logic(name: '${name}_tail', width: indexWidth);
    final headValid = Logic(name: '${name}_head_valid');
    final available = Logic(name: '${name}_available', width: countWidth);
    final write = DataPortInterface(indexWidth, indexWidth);
    final read = SynchronousReadDataPortInterface(indexWidth, indexWidth);
    final allocationOffered = initialized & headValid;
    final allocationAccepted = allocationOffered & localAllocate;
    final hasFree = available.neq(0);
    final allocationNeedsRefill = allocationAccepted & available.gt(1);
    final readLimiter = OutstandingRequestLimiter(
      clk: localClk,
      reset: localReset,
      requestRequested: allocationNeedsRefill,
      responseValid: read.valid,
      maximumOutstanding: 1,
      name: '${name}_read_limiter',
    );
    final releaseCanReplaceLast = allocationAccepted & available.eq(1);
    final releaseCanAppend = hasFree & ~releaseCanReplaceLast;
    final releaseReady =
        initialized & (available.lt(capacity) | allocationAccepted);
    final releaseAccepted = localRelease & releaseReady;
    addOutput('canAllocate') <= allocationOffered;
    addOutput('allocatedIndex', width: indexWidth) <= head;
    addOutput('allocateAccepted') <= allocationAccepted;
    addOutput('canRelease') <= releaseReady;
    addOutput('releaseAccepted') <= releaseAccepted;
    final initLast = initIndex.eq(capacity - 1);
    final initializingNow = ~initialized;
    write.en <= initializingNow | (releaseAccepted & releaseCanAppend);
    write.addr <= mux(initializingNow, initIndex, tail);
    write.data <=
        mux(
          initializingNow,
          mux(initLast, Const(0, width: indexWidth), initIndex + 1),
          localReleaseIndex,
        );
    read.en <= readLimiter.requestIssued;
    read.addr <= head;
    memoryBinding = this.memoryFunctor(
      clk: localClk,
      reset: localReset,
      writePorts: [write],
      readPorts: [read],
      entryCount: capacity,
      readLatency: memoryReadLatency,
      readUnderWrite: readUnderWrite,
      name: '${name}_free_list',
    );

    addOutput('availableCount', width: countWidth) <= available;
    addOutput('initializing') <= initializingNow;
    addOutput('exhausted') <= initialized & available.eq(0);
    final lastIndex = Const(capacity - 1, width: indexWidth);
    final nextInitIndex =
        mux(initLast, Const(0, width: indexWidth), initIndex + 1);
    Sequential(localClk, reset: localReset, resetValues: {
      initialized: 0,
      initIndex: 0,
      head: 0,
      tail: 0,
      headValid: 0,
      available: 0,
    }, [
      If(initializingNow, then: [
        initIndex < nextInitIndex,
        If(initLast, then: [
          initialized < 1,
          head < 0,
          tail < lastIndex,
          headValid < 1,
          available < capacity,
        ]),
      ], orElse: [
        If(allocationAccepted & ~releaseAccepted,
            then: [available < available - 1]),
        If(~allocationAccepted & releaseAccepted,
            then: [available < available + 1]),
        If(allocationAccepted, then: [headValid < 0]),
        If(read.valid, then: [
          head < read.data,
          headValid < 1,
        ]),
        If(releaseAccepted, then: [
          tail < localReleaseIndex,
          If(~hasFree | releaseCanReplaceLast, then: [
            head < localReleaseIndex,
            headValid < 1,
          ]),
        ]),
      ]),
    ]);
  }
}

String _memoryIndexAllocatorIdentity(
        SynchronousMemoryFunctor? memoryFunctor,
        MemoryConfiguration? memoryConfiguration,
        int capacity,
        int memoryReadLatency,
        SynchronousRamReadUnderWrite readUnderWrite) =>
    (memoryFunctor ??
            _selectIndexAllocatorMemoryFunctor(
              memoryConfiguration,
              indexWidth: max(1, capacity.log2Ceil),
              capacity: capacity,
              readLatency: memoryReadLatency,
              readUnderWrite: readUnderWrite,
            ))
        .identity;

/// Allocates free indices from a synchronous-memory-backed linked free list.
///
/// This is the ready/valid shell of [MemoryIndexAllocator]; see the core
/// for allocation timing and initialization.
/// {@category Memory}
class ReadyValidMemoryIndexAllocator extends Module
    implements ReadyValidIndexAllocator {
  /// Number of indices managed by this allocator.
  @override
  final int capacity;

  /// Width required to address every managed index.
  @override
  final int indexWidth;

  /// Protocol-neutral allocator core.
  late final MemoryIndexAllocator core;

  /// Backing implementation for linked-list next pointers.
  SynchronousMemoryFunctor get memoryFunctor => core.memoryFunctor;

  /// Resolved free-list storage implementation and effective timing.
  SynchronousMemoryBinding get memoryBinding => core.memoryBinding;

  /// Irrevocable stream of allocated free indices.
  @override
  late final IrrevocableReadyValidInterface<Logic> allocation;

  /// Stream returning indices to the free list.
  @override
  late final ReadyValidInterface<TagRelease> release;

  /// Number of currently free indices.
  @override
  Logic get availableCount => output('availableCount');

  /// High while reset-time free-list initialization is running.
  Logic get initializing => output('initializing');

  @override
  Logic get exhausted => output('exhausted');

  /// Collision behavior requested from the free-list backing memory.
  final SynchronousRamReadUnderWrite readUnderWrite;

  /// Fixed latency of a free-list next-pointer read.
  final int memoryReadLatency;

  /// Creates a synchronous-memory-backed index allocator.
  ReadyValidMemoryIndexAllocator({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Logic> allocation,
    required ReadyValidInterface<TagRelease> release,
    required this.capacity,
    SynchronousMemoryFunctor? memoryFunctor,
    MemoryConfiguration? memoryConfiguration,
    this.readUnderWrite = SynchronousRamReadUnderWrite.readFirst,
    this.memoryReadLatency = 1,
    super.name = 'ready_valid_memory_index_allocator',
  })  : indexWidth = max(1, capacity.log2Ceil),
        super(
          definitionName: 'ReadyValidMemoryIndexAllocator_C${capacity}_'
              'L${memoryReadLatency}_U${readUnderWrite.name}_'
              'S${_memoryIndexAllocatorIdentity(
            memoryFunctor,
            memoryConfiguration,
            capacity,
            memoryReadLatency,
            readUnderWrite,
          )}',
        ) {
    if (allocation.data.width != indexWidth ||
        release.data.tag.width != indexWidth) {
      throw ArgumentError(
          'Allocation and release indices must be $indexWidth bits wide.');
    }
    allocation.requireConsumerComposableWith(ReadyValidContract.irrevocable,
        providerName: name);
    release.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.allocation = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<Logic>(allocation.data.clone()),
      allocation,
      PairRole.provider,
      uniquify: (original) => 'allocation_$original',
    );
    this.release = addPairInterface(release, PairRole.consumer,
        uniquify: (original) => 'release_$original');
    final allocate = Logic(name: '${name}_allocate');
    final returned = Logic(name: '${name}_returned');
    final released = this.release.data.cloneTyped(name: '${name}_released');
    core = MemoryIndexAllocator(
      clk: localClk,
      reset: localReset,
      allocate: allocate,
      release: returned,
      releaseIndex: released.tag,
      capacity: capacity,
      memoryFunctor: memoryFunctor,
      memoryConfiguration: memoryConfiguration,
      readUnderWrite: readUnderWrite,
      memoryReadLatency: memoryReadLatency,
      name: '${name}_core',
    );
    // The core qualifies both actions with its own conditions.
    ReadyValidEgressAttachmentPolicy<Logic>(coreGatesTransfer: true).attach(
      downstream: this.allocation,
      offerValid: core.canAllocate,
      payload: core.allocatedIndex,
      transfer: allocate,
    );
    ReadyValidIngressAttachmentPolicy<TagRelease>(
      supportsSameCycleReplacement: true,
      storageDepth: capacity,
      coreGatesAccept: true,
    ).attach(
      upstream: this.release,
      canAccept: core.canRelease,
      accept: returned,
      payload: released,
    );
    addOutput('availableCount', width: core.availableCount.width) <=
        core.availableCount;
    addOutput('initializing') <= core.initializing;
    addOutput('exhausted') <= core.exhausted;
  }
}
