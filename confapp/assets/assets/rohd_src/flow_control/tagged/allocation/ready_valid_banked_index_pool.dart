// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_banked_index_pool.dart
// Ready/valid shell for banked multi-lane allocation and release.
//
// 2026 August 31
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/allocation/banked_index_pool_core.dart';
import 'package:rohd_hcl/src/flow_control/tagged/allocation/index_allocator.dart';
import 'package:rohd_hcl/src/flow_control/tagged/allocation/ready_valid_multi_index_pool.dart';
import 'package:rohd_hcl/src/flow_control/tagged/allocation/ready_valid_prefetched_index_pool.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/allocation/tag_release.dart';
import 'package:rohd_hcl/src/memory/contracts/memory_backing.dart';
import 'package:rohd_hcl/src/memory/contracts/synchronous_memory.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';
import 'package:rohd_hcl/src/memory/storage/banked_memory_layout.dart';

String _bankedIndexPoolDefinitionName(
        int capacity,
        int bankCount,
        int releaseLaneCount,
        List<int>? initiallyAvailableIndices,
        MemoryBankingPolicy bankingPolicy,
        String allocationPolicyName,
        String bankImplementationName) =>
    'ReadyValidBankedIndexPool_C${capacity}_B${bankCount}_'
    'R${releaseLaneCount}_I${initiallyAvailableIndices?.join('_') ?? 'all'}_'
    'M${bankingPolicy.name}_P${allocationPolicyName}_'
    'S$bankImplementationName';

RestorableMultiIndexAllocator _buildReadyValidBankedIndexPool(
        {required Logic clk,
        required Logic reset,
        required Logic quiesce,
        required List<ReadyValidInterface<Logic>> allocations,
        required List<ReadyValidInterface<TagRelease>> releases,
        required ReadyValidInterface<Logic> restore,
        required int capacity,
        required List<int>? initiallyAvailableIndices,
        required String name}) =>
    ReadyValidBankedIndexPool(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        allocations: allocations,
        releases: releases,
        restore: restore,
        capacity: capacity,
        initiallyAvailableIndices: initiallyAvailableIndices,
        name: name);

/// Interleaved banked restorable multi-index allocator implementation.
const readyValidBankedIndexPoolFunctor = RestorableMultiIndexAllocatorFunctor(
    'bankedInterleaved', _buildReadyValidBankedIndexPool);

RestorableMultiIndexAllocator _buildReadyValidBankedIndexPoolModel(
        {required Logic clk,
        required Logic reset,
        required Logic quiesce,
        required List<ReadyValidInterface<Logic>> allocations,
        required List<ReadyValidInterface<TagRelease>> releases,
        required ReadyValidInterface<Logic> restore,
        required int capacity,
        required List<int>? initiallyAvailableIndices,
        required String name}) =>
    ReadyValidBankedIndexPool(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        allocations: allocations,
        releases: releases,
        restore: restore,
        capacity: capacity,
        initiallyAvailableIndices: initiallyAvailableIndices,
        bankImplementation: readyValidMultiIndexPoolModelFunctor,
        name: name);

/// Interleaved allocator with simulation-only software-backed bank ownership.
const readyValidBankedIndexPoolModelFunctor =
    RestorableMultiIndexAllocatorFunctor(
        'bankedInterleavedModel', _buildReadyValidBankedIndexPoolModel);

/// Creates an interleaved banked allocator with prefetched memory-backed banks.
RestorableMultiIndexAllocatorFunctor readyValidPrefetchedBankedIndexPoolFunctor(
    {SynchronousMemoryFunctor? memoryFunctor,
    MemoryConfiguration? memoryConfiguration,
    int memoryReadLatency = 1,
    int prefetchDepth = 2,
    int? releaseBufferDepth}) {
  final bankImplementation = readyValidPrefetchedIndexPoolFunctor(
      memoryFunctor: memoryFunctor,
      memoryConfiguration: memoryConfiguration,
      memoryReadLatency: memoryReadLatency,
      prefetchDepth: prefetchDepth,
      releaseBufferDepth: releaseBufferDepth);
  return RestorableMultiIndexAllocatorFunctor(
      'banked_${bankImplementation.identity}',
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
          ReadyValidBankedIndexPool(
              clk: clk,
              reset: reset,
              quiesce: quiesce,
              allocations: allocations,
              releases: releases,
              restore: restore,
              capacity: capacity,
              initiallyAvailableIndices: initiallyAvailableIndices,
              bankImplementation: bankImplementation,
              name: name));
}

/// Ready/valid shell for [BankedIndexPool], which composes independent
/// index-allocation banks into one global identity pool.
///
/// Each bank owns one irrevocable allocation lane. Global indices are mapped
/// through [layout], so allocation lanes are bank identities rather than age
/// or priority identities. Every ordered global release lane is routed into a
/// corresponding release lane on every bank; several same-cycle releases may
/// therefore target one bank without arbitration or loss.
///
/// Snapshot restore is atomic across banks. Each bank must quiesce retained
/// allocation offers and drain offered releases before the global restore is
/// accepted. [allocatedMasksAfterAllocationPrefixes] preserves global lane
/// prefix semantics even though ownership is physically partitioned.
/// {@category Flow Control}
class ReadyValidBankedIndexPool extends Module
    implements RestorableMultiIndexAllocator {
  @override
  StateTransactionCapabilities get stateTransactionCapabilities =>
      StateTransactionCapabilities.quiescedHardwareRestore;

  @override
  final int capacity;

  @override
  final int indexWidth;

  @override
  final int allocationLaneCount;

  @override
  final int releaseLaneCount;

  /// Flat index to bank and local-row geometry.
  final BankedMemoryLayout layout;

  /// Stable identity of each bank's allocation policy.
  final String allocationPolicyName;

  /// One independently allocatable ownership bank per allocation lane.
  late final List<RestorableMultiIndexAllocator> banks;

  @override
  late final List<IrrevocableReadyValidInterface<Logic>> allocations;

  @override
  late final List<ReadyValidInterface<TagRelease>> releases;

  @override
  late final ReadyValidInterface<Logic> restore;

  @override
  late final List<Logic> allocatedMasksAfterAllocationPrefixes;

  /// Free-entry count reported independently by each bank.
  late final List<Logic> bankAvailableCounts;

  /// One exhausted indication per bank.
  Logic get bankExhausted => output('bankExhausted');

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

  /// Creates one banked global index pool.
  ReadyValidBankedIndexPool(
      {required Logic clk,
      required Logic reset,
      required Logic quiesce,
      required List<ReadyValidInterface<Logic>> allocations,
      required List<ReadyValidInterface<TagRelease>> releases,
      required ReadyValidInterface<Logic> restore,
      required this.capacity,
      List<int>? initiallyAvailableIndices,
      MemoryBankingPolicy bankingPolicy = MemoryBankingPolicy.interleaved,
      IndexAllocationGenerator allocationGenerator =
          lowestFreeIndexAllocationGenerator,
      this.allocationPolicyName = 'lowestFree',
      RestorableMultiIndexAllocatorFunctor? bankImplementation,
      super.name = 'ready_valid_banked_index_pool'})
      : indexWidth = max(1, capacity.log2Ceil),
        allocationLaneCount = allocations.length,
        releaseLaneCount = releases.length,
        layout = BankedMemoryLayout(
            entryCount: capacity,
            bankCount: allocations.length,
            policy: bankingPolicy),
        super(
            definitionName: _bankedIndexPoolDefinitionName(
                capacity,
                allocations.length,
                releases.length,
                initiallyAvailableIndices,
                bankingPolicy,
                allocationPolicyName,
                bankImplementation?.identity ?? 'flatBitmap')) {
    if (allocations.any((allocation) => allocation.data.width != indexWidth) ||
        releases.any((release) => release.data.tag.width != indexWidth) ||
        restore.data.width != capacity) {
      throw ArgumentError(
          'Allocation, release, and restore shapes must match capacity.');
    }
    for (final allocation in allocations) {
      allocation.requireConsumerComposableWith(ReadyValidContract.irrevocable,
          providerName: name);
    }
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
      for (var bank = 0; bank < allocationLaneCount; bank++)
        addPairInterfaceFrom(
          IrrevocableReadyValidInterface(allocations[bank].data.clone()),
          allocations[bank],
          PairRole.provider,
          uniquify: (original) => 'allocation_${bank}_$original',
        )
    ];
    this.releases = [
      for (var lane = 0; lane < releaseLaneCount; lane++)
        addPairInterface(releases[lane], PairRole.consumer,
            uniquify: (original) => 'release_${lane}_$original')
    ];
    this.restore = addPairInterface(restore, PairRole.consumer,
        uniquify: (original) => 'restore_$original');

    final allocate = [
      for (var bank = 0; bank < allocationLaneCount; bank++)
        Logic(name: '${name}_allocate_$bank')
    ];
    final release = [
      for (var lane = 0; lane < releaseLaneCount; lane++)
        Logic(name: '${name}_release_$lane')
    ];
    final releaseData = [
      for (final release in this.releases) cloneTypedPayload(release.data)
    ];
    final restoreAction = Logic(name: '${name}_restore');
    final restoreMask = cloneInterfacePayload(this.restore.data);
    // The core checks its own configuration: the lane counts, the bank
    // policy, and the initially available indices.
    final core = BankedIndexPool(
      clk: localClk,
      reset: localReset,
      quiesce: localQuiesce,
      allocate: allocate,
      release: release,
      releaseIndices: [for (final data in releaseData) data.tag],
      restore: restoreAction,
      restoreMask: restoreMask,
      capacity: capacity,
      initiallyAvailableIndices: initiallyAvailableIndices,
      bankingPolicy: bankingPolicy,
      allocationGenerator: allocationGenerator,
      allocationPolicyName: allocationPolicyName,
      bankImplementation: bankImplementation,
      name: '${name}_core',
    );
    banks = core.banks;

    for (var bank = 0; bank < allocationLaneCount; bank++) {
      final offer = cloneTypedPayload(this.allocations[bank].data);
      connectPackedPayload(offer, core.allocationIndices[bank]);
      ReadyValidEgressAttachmentPolicy<Logic>(coreGatesTransfer: true).attach(
        downstream: this.allocations[bank],
        offerValid: core.allocationValid[bank],
        payload: offer,
        transfer: allocate[bank],
      );
    }
    for (var lane = 0; lane < releaseLaneCount; lane++) {
      ReadyValidIngressAttachmentPolicy<TagRelease>(
        supportsSameCycleReplacement: true,
        coreGatesAccept: true,
      ).attach(
        upstream: this.releases[lane],
        canAccept: core.canRelease[lane],
        accept: release[lane],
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

    addOutput('allocatedMask', width: capacity) <= core.allocatedMask;
    addOutput('allocatedCount', width: core.allocatedCount.width) <=
        core.allocatedCount;
    addOutput('availableCount', width: core.availableCount.width) <=
        core.availableCount;
    addOutput('exhausted') <= core.exhausted;
    addOutput('quiesced') <= core.quiesced;
    addOutput('retainedAllocationLanes', width: allocationLaneCount) <=
        core.retainedAllocationLanes;
    addOutput('invalidReleases', width: releaseLaneCount) <=
        core.invalidReleases;
    addOutput('doubleReleases', width: releaseLaneCount) <= core.doubleReleases;
    addOutput('invalidAllocationSelections', width: allocationLaneCount) <=
        core.invalidAllocationSelections;
    addOutput('bankExhausted', width: allocationLaneCount) <=
        core.bankExhausted;
    bankAvailableCounts = [
      for (var bank = 0; bank < allocationLaneCount; bank++)
        addOutput('bankAvailableCount$bank',
            width: core.bankAvailableCounts[bank].width)
          ..gets(core.bankAvailableCounts[bank])
    ];
    allocatedMasksAfterAllocationPrefixes = [
      for (var prefix = 0; prefix <= allocationLaneCount; prefix++)
        addOutput('allocatedMaskAfterAllocationPrefix$prefix', width: capacity)
          ..gets(core.allocatedMasksAfterAllocationPrefixes[prefix])
    ];
  }
}
