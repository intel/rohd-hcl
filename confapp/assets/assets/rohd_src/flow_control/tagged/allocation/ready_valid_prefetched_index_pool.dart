// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_prefetched_index_pool.dart
// Restorable free-index ownership with a prefetched synchronous-memory ring.
//
// 2026 August 31
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/allocation/index_allocator.dart';
import 'package:rohd_hcl/src/flow_control/tagged/allocation/prefetched_index_pool_core.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/allocation/tag_release.dart';
import 'package:rohd_hcl/src/memory/contracts/memory_backing.dart';
import 'package:rohd_hcl/src/memory/contracts/synchronous_memory.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';

String _prefetchedIndexPoolDefinitionName(
        int capacity,
        int releaseLaneCount,
        int readLatency,
        int prefetchDepth,
        int releaseBufferDepth,
        List<int>? initiallyAvailableIndices,
        SynchronousMemoryFunctor memoryFunctor) =>
    'ReadyValidPrefetchedIndexPool_C${capacity}_R${releaseLaneCount}_'
    'L${readLatency}_P${prefetchDepth}_B${releaseBufferDepth}_'
    'I${initiallyAvailableIndices?.join('_') ?? 'all'}_'
    'S${memoryFunctor.identity}';

SynchronousMemoryFunctor _selectPrefetchedIndexPoolMemoryFunctor(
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

/// Restorable single-allocation free-index pool with synchronous storage.
///
/// This is the ready/valid shell of [PrefetchedIndexPool].
///
/// The authoritative allocated bitmap remains in flops for immediate release
/// validation, global snapshot visibility, and recovery. Free indices are held
/// in a FIFO ring backed by [memoryFunctor]. [prefetchDepth] hides fixed memory
/// latency behind an irrevocable allocation stream.
///
/// All ordered release lanes share a small flop staging queue and may accept in
/// one cycle, including several releases targeting this bank. The queue drains
/// one index per cycle into the 1R1W free-index ring. During quiesce, retained
/// allocation responses and releases drain before [restore] becomes ready.
/// Accepted restore flushes prefetched and outstanding reads, replaces the
/// ownership bitmap, and rebuilds the free ring one row per cycle.
/// {@category Flow Control}
class ReadyValidPrefetchedIndexPool extends Module
    implements RestorableMultiIndexAllocator {
  @override
  StateTransactionCapabilities get stateTransactionCapabilities =>
      StateTransactionCapabilities.quiescedHardwareRestore;

  @override
  final int capacity;

  @override
  final int indexWidth;

  @override
  final int allocationLaneCount = 1;

  @override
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

  @override
  late final List<IrrevocableReadyValidInterface<Logic>> allocations;

  @override
  late final List<ReadyValidInterface<TagRelease>> releases;

  @override
  late final ReadyValidInterface<Logic> restore;

  @override
  late final List<Logic> allocatedMasksAfterAllocationPrefixes;

  /// High while reset or restore rebuilds the free-index ring.
  Logic get rebuilding => output('rebuilding');

  /// Number of accepted releases waiting for a ring write.
  Logic get bufferedReleaseCount => output('bufferedReleaseCount');

  /// Number of free indices currently stored in the memory ring.
  Logic get backingCount => output('backingCount');

  /// Number of raw reads awaiting a memory response.
  Logic get outstandingReads => output('outstandingReads');

  /// High when a stale response arrives after restore flushes read ownership.
  Logic get staleResponse => output('staleResponse');

  @override
  Logic get allocatedMask => output('allocatedMask');

  @override
  Logic get allocatedCount => output('allocatedCount');

  @override
  Logic get availableCount => output('availableCount');

  @override
  Logic get exhausted => output('exhausted');

  @override
  Logic get quiesced => output('quiesced');

  @override
  Logic get retainedAllocationLanes => output('retainedAllocationLanes');

  @override
  Logic get invalidReleases => output('invalidReleases');

  @override
  Logic get doubleReleases => output('doubleReleases');

  @override
  Logic get invalidAllocationSelections =>
      output('invalidAllocationSelections');

  /// Creates a restorable prefetched index pool.
  ReadyValidPrefetchedIndexPool(
      {required Logic clk,
      required Logic reset,
      required Logic quiesce,
      required List<ReadyValidInterface<Logic>> allocations,
      required List<ReadyValidInterface<TagRelease>> releases,
      required ReadyValidInterface<Logic> restore,
      required this.capacity,
      SynchronousMemoryFunctor? memoryFunctor,
      MemoryConfiguration? memoryConfiguration,
      this.memoryReadLatency = 1,
      this.prefetchDepth = 2,
      int? releaseBufferDepth,
      List<int>? initiallyAvailableIndices,
      super.name = 'ready_valid_prefetched_index_pool'})
      : indexWidth = max(1, capacity.log2Ceil),
        releaseLaneCount = releases.length,
        releaseBufferDepth = releaseBufferDepth ?? max(2, releases.length * 2),
        super(
            definitionName: _prefetchedIndexPoolDefinitionName(
                capacity,
                releases.length,
                memoryReadLatency,
                prefetchDepth,
                releaseBufferDepth ?? max(2, releases.length * 2),
                initiallyAvailableIndices,
                memoryFunctor ??
                    _selectPrefetchedIndexPoolMemoryFunctor(
                      memoryConfiguration,
                      capacity: capacity,
                      indexWidth: max(1, capacity.log2Ceil),
                      memoryReadLatency: memoryReadLatency,
                    ))) {
    this.memoryFunctor = memoryFunctor ??
        _selectPrefetchedIndexPoolMemoryFunctor(
          memoryConfiguration,
          capacity: capacity,
          indexWidth: indexWidth,
          memoryReadLatency: memoryReadLatency,
        );
    if (allocations.length != 1) {
      throw ArgumentError('Exactly one allocation lane is required.');
    }
    if (allocations.single.data.width != indexWidth) {
      throw ArgumentError('The allocation shape must match capacity.');
    }
    allocations.single.requireConsumerComposableWith(
        ReadyValidContract.irrevocable,
        providerName: name);
    for (final release in releases) {
      release.requireProviderComposableWith(ReadyValidContract.readyAndValid,
          consumerName: name);
    }
    restore.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localQuiesce = addInput('quiesce', quiesce);
    this.allocations = [
      addPairInterfaceFrom(
        IrrevocableReadyValidInterface(allocations.single.data.clone()),
        allocations.single,
        PairRole.provider,
        uniquify: (original) => 'allocation_0_$original',
      )
    ];
    this.releases = [
      for (var lane = 0; lane < releaseLaneCount; lane++)
        addPairInterface(releases[lane], PairRole.consumer,
            uniquify: (original) => 'release_${lane}_$original')
    ];
    this.restore = addPairInterface(restore, PairRole.consumer,
        uniquify: (original) => 'restore_$original');

    final allocate = Logic(name: '${name}_allocate');
    final releaseActions = [
      for (var lane = 0; lane < releaseLaneCount; lane++)
        Logic(name: '${name}_release_$lane')
    ];
    final releaseData = [
      for (final release in this.releases) cloneTypedPayload(release.data)
    ];
    final restoreAction = Logic(name: '${name}_restore');
    final restoreMask = cloneInterfacePayload(this.restore.data);
    final core = PrefetchedIndexPool(
        clk: localClk,
        reset: localReset,
        quiesce: localQuiesce,
        allocate: allocate,
        releases: releaseActions,
        releaseIndices: [for (final data in releaseData) data.tag],
        restore: restoreAction,
        restoreMask: restoreMask,
        capacity: capacity,
        memoryFunctor: this.memoryFunctor,
        memoryReadLatency: memoryReadLatency,
        prefetchDepth: prefetchDepth,
        releaseBufferDepth: this.releaseBufferDepth,
        initiallyAvailableIndices: initiallyAvailableIndices,
        name: '${name}_core');
    memoryBinding = core.memoryBinding;

    ReadyValidEgressAttachmentPolicy<Logic>(coreGatesTransfer: true).attach(
      downstream: this.allocations.single,
      offerValid: core.allocationValid,
      payload: core.allocatedIndex,
      transfer: allocate,
    );
    for (var lane = 0; lane < releaseLaneCount; lane++) {
      ReadyValidIngressAttachmentPolicy<TagRelease>(
        supportsSameCycleReplacement: false,
        coreGatesAccept: true,
      ).attach(
        upstream: this.releases[lane],
        canAccept: core.canRelease,
        accept: releaseActions[lane],
        payload: releaseData[lane],
      );
    }
    ReadyValidIngressAttachmentPolicy<Logic>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    ).attach(
      upstream: this.restore,
      canAccept: core.canRestore,
      accept: restoreAction,
      payload: restoreMask,
    );

    allocatedMasksAfterAllocationPrefixes = [
      addOutput('allocatedMaskAfterAllocationPrefix0', width: capacity)
        ..gets(core.allocatedMaskAfterReleases),
      addOutput('allocatedMaskAfterAllocationPrefix1', width: capacity)
        ..gets(core.allocatedMaskAfterAllocation)
    ];
    addOutput('allocatedMask', width: capacity) <= core.allocatedMask;
    addOutput('allocatedCount', width: core.allocatedCount.width) <=
        core.allocatedCount;
    addOutput('availableCount', width: core.availableCount.width) <=
        core.availableCount;
    addOutput('exhausted') <= core.exhausted;
    addOutput('quiesced') <= core.quiesced;
    addOutput('retainedAllocationLanes') <= core.allocationRetained;
    addOutput('invalidReleases', width: releaseLaneCount) <=
        core.invalidReleases;
    addOutput('doubleReleases', width: releaseLaneCount) <= core.doubleReleases;
    addOutput('invalidAllocationSelections') <= Const(0);
    addOutput('rebuilding') <= core.rebuilding;
    addOutput('bufferedReleaseCount', width: core.bufferedReleaseCount.width) <=
        core.bufferedReleaseCount;
    addOutput('backingCount', width: core.backingCount.width) <=
        core.backingCount;
    addOutput('outstandingReads', width: core.outstandingReads.width) <=
        core.outstandingReads;
    addOutput('staleResponse') <= core.staleResponse;
  }
}

/// Creates a prefetched restorable bank implementation.
RestorableMultiIndexAllocatorFunctor readyValidPrefetchedIndexPoolFunctor(
    {SynchronousMemoryFunctor? memoryFunctor,
    MemoryConfiguration? memoryConfiguration,
    int memoryReadLatency = 1,
    int prefetchDepth = 2,
    int? releaseBufferDepth}) {
  final backingIdentity = memoryFunctor?.identity ??
      resolveMemoryConfiguration(memoryConfiguration).implementationIdentity;
  return RestorableMultiIndexAllocatorFunctor(
      'prefetched_${backingIdentity}_L${memoryReadLatency}_P$prefetchDepth'
      '${releaseBufferDepth == null ? '' : '_B$releaseBufferDepth'}',
      (
              {required clk,
              required reset,
              required quiesce,
              required allocations,
              required releases,
              required restore,
              required capacity,
              required initiallyAvailableIndices,
              required name}) =>
          ReadyValidPrefetchedIndexPool(
              clk: clk,
              reset: reset,
              quiesce: quiesce,
              allocations: allocations,
              releases: releases,
              restore: restore,
              capacity: capacity,
              memoryFunctor: memoryFunctor,
              memoryConfiguration: memoryConfiguration,
              memoryReadLatency: memoryReadLatency,
              prefetchDepth: min(prefetchDepth, capacity),
              releaseBufferDepth: releaseBufferDepth,
              initiallyAvailableIndices: initiallyAvailableIndices,
              name: name));
}
