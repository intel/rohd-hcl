// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// free_index_queue.dart
// FIFO-policy free-index allocator with a pipelined synchronous-memory ring.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

SynchronousMemoryFunctor _selectFreeIndexQueueMemoryFunctor(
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

String _freeIndexQueueMemoryIdentity(
  SynchronousMemoryFunctor? memoryFunctor,
  MemoryConfiguration? configuration, {
  required int indexWidth,
  required int capacity,
  required int readLatency,
  required SynchronousRamReadUnderWrite readUnderWrite,
}) =>
    (memoryFunctor ??
            _selectFreeIndexQueueMemoryFunctor(
              configuration,
              indexWidth: indexWidth,
              capacity: capacity,
              readLatency: readLatency,
              readUnderWrite: readUnderWrite,
            ))
        .identity;

/// Protocol-neutral FIFO-policy free-index allocator core.
///
/// Free indices live in a synchronous-memory ring. Unlike
/// [MemoryIndexAllocator], each backing-store read address is independent
/// of its response. [prefetchDepth] controls the number of raw responses that
/// may be buffered or outstanding, allowing reads to pipeline. A depth greater
/// than [memoryReadLatency] sustains one allocation per cycle after warm-up
/// while free indices remain available.
///
/// A same-cycle read and release may access the same full-ring slot. Therefore
/// the backing store must provide [SynchronousRamReadUnderWrite.readFirst]
/// behavior. [ReadyValidFreeIndexQueue] is the ready/valid shell.
/// {@category Memory}
class FreeIndexQueue extends Module implements IndexAllocator {
  @override
  final int capacity;

  @override
  final int indexWidth;

  /// Maximum buffered or outstanding backing-store reads.
  final int prefetchDepth;

  /// Backing implementation for the free-index ring.
  late final SynchronousMemoryFunctor memoryFunctor;

  /// Resolved ring-storage implementation and effective timing.
  late final SynchronousMemoryBinding memoryBinding;

  /// Fixed latency of a backing-store read.
  final int memoryReadLatency;

  /// Required backing-store collision behavior.
  final SynchronousRamReadUnderWrite readUnderWrite;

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

  /// Creates a FIFO-policy, prefetching free-index allocator core.
  FreeIndexQueue({
    required Logic clk,
    required Logic reset,
    required Logic allocate,
    required Logic release,
    required Logic releaseIndex,
    required this.capacity,
    required this.prefetchDepth,
    SynchronousMemoryFunctor? memoryFunctor,
    MemoryConfiguration? memoryConfiguration,
    this.memoryReadLatency = 1,
    this.readUnderWrite = SynchronousRamReadUnderWrite.readFirst,
    super.name = 'free_index_queue',
  })  : indexWidth = max(1, capacity.log2Ceil),
        super(
          definitionName: 'FreeIndexQueue_C${capacity}_'
              'L${memoryReadLatency}_P${prefetchDepth}_'
              'U${readUnderWrite.name}_S${_freeIndexQueueMemoryIdentity(
            memoryFunctor,
            memoryConfiguration,
            indexWidth: max(1, capacity.log2Ceil),
            capacity: capacity,
            readLatency: memoryReadLatency,
            readUnderWrite: readUnderWrite,
          )}',
        ) {
    if (capacity < 1 || memoryReadLatency < 1 || prefetchDepth < 1) {
      throw ArgumentError(
          'capacity, memoryReadLatency, and prefetchDepth must be positive.');
    }
    if (prefetchDepth > capacity) {
      throw ArgumentError.value(
          prefetchDepth, 'prefetchDepth', 'Must not exceed capacity.');
    }
    if (readUnderWrite != SynchronousRamReadUnderWrite.readFirst) {
      throw ArgumentError.value(
        readUnderWrite,
        'readUnderWrite',
        'FreeIndexQueue requires readFirst behavior.',
      );
    }
    if (releaseIndex.width != indexWidth) {
      throw ArgumentError('Release indices must be $indexWidth bits wide.');
    }
    this.memoryFunctor = memoryFunctor ??
        _selectFreeIndexQueueMemoryFunctor(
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
    final readPointer = Logic(name: '${name}_read_pointer', width: indexWidth);
    final writePointer =
        Logic(name: '${name}_write_pointer', width: indexWidth);
    final available = Logic(name: '${name}_available', width: countWidth);
    final backingCount =
        Logic(name: '${name}_backing_count', width: countWidth);
    final write = DataPortInterface(indexWidth, indexWidth);
    final read = SynchronousReadDataPortInterface(indexWidth, indexWidth);
    final held = IrrevocableReadyValidInterface<Logic>(
        Logic(name: '${name}_held_index', width: indexWidth));
    held.ready <= localAllocate;
    final responseBuffer = MemoryReadResponseBuffer<Logic>(
      clk: localClk,
      reset: localReset,
      responseValid: read.valid,
      responseData: read.data,
      downstream: held,
      depth: prefetchDepth,
      name: '${name}_prefetch',
    );
    final readRequest = Logic(name: '${name}_read_request');
    final readLimiter = OutstandingRequestLimiter(
      clk: localClk,
      reset: localReset,
      requestRequested: readRequest,
      responseValid: read.valid,
      maximumOutstanding: prefetchDepth,
      name: '${name}_read_limiter',
    );
    final responseCountWidth = max(
      responseBuffer.occupancy.width,
      readLimiter.outstanding.width,
    );
    final bufferedOrOutstanding =
        responseBuffer.occupancy.zeroExtend(responseCountWidth + 1) +
            readLimiter.outstanding.zeroExtend(responseCountWidth + 1);
    final allocationAccepted = held.valid & localAllocate;
    final releaseReady =
        initialized & (available.lt(capacity) | allocationAccepted);
    final releaseAccepted = localRelease & releaseReady;
    final canReserveResponse =
        bufferedOrOutstanding.lt(prefetchDepth) | allocationAccepted;
    readRequest <= initialized & backingCount.neq(0) & canReserveResponse;
    final readIssue = readLimiter.requestIssued;
    final initializingNow = ~initialized;
    final initLast = initIndex.eq(capacity - 1);

    addOutput('canAllocate') <= held.valid;
    addOutput('allocatedIndex', width: indexWidth) <= held.data;
    addOutput('allocateAccepted') <= allocationAccepted;
    addOutput('canRelease') <= releaseReady;
    addOutput('releaseAccepted') <= releaseAccepted;
    write.en <= initializingNow | releaseAccepted;
    write.addr <= mux(initializingNow, initIndex, writePointer);
    write.data <= mux(initializingNow, initIndex, localReleaseIndex);
    read.en <= readIssue;
    read.addr <= readPointer;
    memoryBinding = this.memoryFunctor(
      clk: localClk,
      reset: localReset,
      writePorts: [write],
      readPorts: [read],
      entryCount: capacity,
      readLatency: memoryReadLatency,
      readUnderWrite: readUnderWrite,
      name: '${name}_ring',
    );

    addOutput('availableCount', width: countWidth) <= available;
    addOutput('initializing') <= initializingNow;
    addOutput('exhausted') <= initialized & available.eq(0);
    final lastAddress = Const(capacity - 1, width: indexWidth);
    final nextInitIndex = mux(
      initLast,
      Const(0, width: indexWidth),
      initIndex + 1,
    );
    final nextReadPointer = mux(
      readPointer.eq(lastAddress),
      Const(0, width: indexWidth),
      readPointer + 1,
    );
    final nextWritePointer = mux(
      writePointer.eq(lastAddress),
      Const(0, width: indexWidth),
      writePointer + 1,
    );
    Sequential(localClk, reset: localReset, resetValues: {
      initialized: 0,
      initIndex: 0,
      readPointer: 0,
      writePointer: 0,
      available: 0,
      backingCount: 0,
    }, [
      If(initializingNow, then: [
        initIndex < nextInitIndex,
        If(initLast, then: [
          initialized < 1,
          readPointer < 0,
          writePointer < 0,
          available < capacity,
          backingCount < capacity,
        ]),
      ], orElse: [
        If(readIssue & ~releaseAccepted,
            then: [backingCount < backingCount - 1]),
        If(~readIssue & releaseAccepted,
            then: [backingCount < backingCount + 1]),
        If(allocationAccepted & ~releaseAccepted,
            then: [available < available - 1]),
        If(~allocationAccepted & releaseAccepted,
            then: [available < available + 1]),
        If(readIssue, then: [readPointer < nextReadPointer]),
        If(releaseAccepted, then: [writePointer < nextWritePointer]),
      ]),
    ]);
  }
}

/// Allocates free indices in FIFO reuse order from a synchronous-memory ring.
///
/// This is the ready/valid shell of [FreeIndexQueue]; see the core for
/// ordering, prefetch, and collision requirements.
/// {@category Memory}
class ReadyValidFreeIndexQueue extends Module
    implements ReadyValidIndexAllocator {
  /// Number of managed indices.
  @override
  final int capacity;

  /// Width required to represent every managed index.
  @override
  final int indexWidth;

  /// Maximum buffered or outstanding backing-store reads.
  final int prefetchDepth;

  /// Protocol-neutral allocator core.
  late final FreeIndexQueue core;

  /// Backing implementation for the free-index ring.
  SynchronousMemoryFunctor get memoryFunctor => core.memoryFunctor;

  /// Resolved ring-storage implementation and effective timing.
  SynchronousMemoryBinding get memoryBinding => core.memoryBinding;

  /// Fixed latency of a backing-store read.
  final int memoryReadLatency;

  /// Required backing-store collision behavior.
  final SynchronousRamReadUnderWrite readUnderWrite;

  /// Irrevocable stream of allocated free indices.
  @override
  late final IrrevocableReadyValidInterface<Logic> allocation;

  /// Stream returning indices to the pool.
  @override
  late final ReadyValidInterface<TagRelease> release;

  /// Number of free indices across the backing ring and prefetch path.
  @override
  Logic get availableCount => output('availableCount');

  /// High while reset-time ring initialization is running.
  Logic get initializing => output('initializing');

  @override
  Logic get exhausted => output('exhausted');

  /// Creates a FIFO-policy, prefetching synchronous free-index allocator.
  ReadyValidFreeIndexQueue({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Logic> allocation,
    required ReadyValidInterface<TagRelease> release,
    required this.capacity,
    required this.prefetchDepth,
    SynchronousMemoryFunctor? memoryFunctor,
    MemoryConfiguration? memoryConfiguration,
    this.memoryReadLatency = 1,
    this.readUnderWrite = SynchronousRamReadUnderWrite.readFirst,
    super.name = 'ready_valid_free_index_queue',
  })  : indexWidth = max(1, capacity.log2Ceil),
        super(
          definitionName: 'ReadyValidFreeIndexQueue_C${capacity}_'
              'L${memoryReadLatency}_P${prefetchDepth}_'
              'U${readUnderWrite.name}_S${_freeIndexQueueMemoryIdentity(
            memoryFunctor,
            memoryConfiguration,
            indexWidth: max(1, capacity.log2Ceil),
            capacity: capacity,
            readLatency: memoryReadLatency,
            readUnderWrite: readUnderWrite,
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
    core = FreeIndexQueue(
      clk: localClk,
      reset: localReset,
      allocate: allocate,
      release: returned,
      releaseIndex: released.tag,
      capacity: capacity,
      prefetchDepth: prefetchDepth,
      memoryFunctor: memoryFunctor,
      memoryConfiguration: memoryConfiguration,
      memoryReadLatency: memoryReadLatency,
      readUnderWrite: readUnderWrite,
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
