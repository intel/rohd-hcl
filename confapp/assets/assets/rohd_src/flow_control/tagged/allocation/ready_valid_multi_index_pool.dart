// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_multi_index_pool.dart
// Ready/valid shell for multi-lane allocation and release of free indices.
//
// 2026 August 30
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/allocation/index_allocator.dart';
import 'package:rohd_hcl/src/flow_control/tagged/allocation/multi_index_pool_core.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/allocation/tag_release.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';
import 'package:rohd_hcl/src/memory/storage/register_file.dart';
import 'package:rohd_hcl/src/models/memory/memory_model.dart';

export 'package:rohd_hcl/src/flow_control/tagged/allocation/multi_index_pool_core.dart'
    show IndexAllocationSelectionMode;

String _multiIndexPoolDefinitionName(
    int capacity,
    int allocationLaneCount,
    int releaseLaneCount,
    List<int>? initiallyAvailableIndices,
    String allocationPolicyName,
    bool demandGated,
    bool masked,
    bool withdrawable,
    IndexAllocationSelectionMode selectionMode,
    String? storageIdentity) {
  final compatibility =
      selectionMode == IndexAllocationSelectionMode.normalized ? '' : '_Scalar';
  return 'ReadyValidMultiIndexPool_C${capacity}_A${allocationLaneCount}_'
      'R${releaseLaneCount}_I${initiallyAvailableIndices?.join('_') ?? 'all'}_'
      'P${allocationPolicyName}_D${demandGated ? 'Y' : 'N'}_'
      'M${masked ? 'Y' : 'N'}_W${withdrawable ? 'Y' : 'N'}$compatibility'
      '${storageIdentity == null ? '' : '_Storage_$storageIdentity'}';
}

RestorableMultiIndexAllocator _buildReadyValidMultiIndexPool(
        {required Logic clk,
        required Logic reset,
        required Logic quiesce,
        required List<ReadyValidInterface<Logic>> allocations,
        required List<ReadyValidInterface<TagRelease>> releases,
        required ReadyValidInterface<Logic> restore,
        required int capacity,
        required List<int>? initiallyAvailableIndices,
        required String name}) =>
    ReadyValidMultiIndexPool(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        allocations: allocations,
        releases: releases,
        restore: restore,
        capacity: capacity,
        initiallyAvailableIndices: initiallyAvailableIndices,
        name: name);

/// Flop-bitmap restorable multi-index allocator implementation.
const readyValidMultiIndexPoolFunctor = RestorableMultiIndexAllocatorFunctor(
    'flatBitmap', _buildReadyValidMultiIndexPool);

RestorableMultiIndexAllocator _buildReadyValidMultiIndexPoolModel(
        {required Logic clk,
        required Logic reset,
        required Logic quiesce,
        required List<ReadyValidInterface<Logic>> allocations,
        required List<ReadyValidInterface<TagRelease>> releases,
        required ReadyValidInterface<Logic> restore,
        required int capacity,
        required List<int>? initiallyAvailableIndices,
        required String name}) =>
    ReadyValidMultiIndexPool(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        allocations: allocations,
        releases: releases,
        restore: restore,
        capacity: capacity,
        initiallyAvailableIndices: initiallyAvailableIndices,
        storageImplementation: registerFileModelFunctor,
        name: name);

/// Flat allocator with simulation-only software-backed ownership.
const readyValidMultiIndexPoolModelFunctor =
    RestorableMultiIndexAllocatorFunctor(
        'flatBitmapModel', _buildReadyValidMultiIndexPoolModel);

/// Ready/valid shell for [MultiIndexPool].
///
/// Each allocation lane is irrevocable and retains its offered index while
/// stalled. Retained offers reserve their indices globally, so other lanes may
/// continue accepting different indices. Release lanes are processed from
/// lowest to highest lane; a later duplicate release is diagnosed and ignored.
/// Valid releases are eligible for same-cycle allocation, with allocation
/// winning ownership when the same index is released and reallocated. During
/// quiesce, fresh allocation stops but releases continue draining; restore
/// waits until no release is offered, so its snapshot is applied afterward.
///
/// Optional [allocationRequests] demand-gate fresh offers independently by
/// lane. Optional [allocationMasks] constrain each lane to a caller-defined
/// subset of the global index space. Once an offer stalls, its selected index
/// is retained independently of later request or mask changes.
/// [allocationWithdraws] explicitly abandons retained offers without allocating
/// their indices, allowing cancellation to reclaim reserved capacity. A
/// fresh offer is unaffected; deassert that lane's request to suppress it.
/// {@category Flow Control}
class ReadyValidMultiIndexPool extends Module
    implements RestorableMultiIndexAllocator {
  @override
  StateTransactionCapabilities get stateTransactionCapabilities =>
      StateTransactionCapabilities.quiescedHardwareRestore;

  /// Number of independently managed indices.
  @override
  final int capacity;

  /// Width required to identify every managed index.
  @override
  final int indexWidth;

  /// Number of independent allocation lanes.
  @override
  final int allocationLaneCount;

  /// Number of ordered release lanes.
  @override
  final int releaseLaneCount;

  /// Stable identity of the configured allocation policy.
  final String allocationPolicyName;

  /// How callback grants and retained candidates are interpreted.
  final IndexAllocationSelectionMode selectionMode;

  /// Independent, stable allocation offers.
  @override
  late final List<IrrevocableReadyValidInterface<Logic>> allocations;

  /// Ordered streams returning previously allocated indices.
  @override
  late final List<ReadyValidInterface<TagRelease>> releases;

  /// Snapshot transaction replacing the complete allocated-index bitmap.
  ///
  /// The transaction is ready only while quiescing and after every retained
  /// allocation offer has drained.
  @override
  late final ReadyValidInterface<Logic> restore;

  /// Ownership after releases and each accepted allocation-lane prefix.
  ///
  /// Entry zero contains ownership after accepted releases. Entry `n + 1`
  /// additionally contains accepted allocation lanes zero through `n`.
  @override
  late final List<Logic> allocatedMasksAfterAllocationPrefixes;

  /// One bit per currently allocated index.
  @override
  Logic get allocatedMask => output('allocatedMask');

  /// Number of currently allocated indices.
  @override
  Logic get allocatedCount => output('allocatedCount');

  /// Number of indices not yet accepted from an allocation lane.
  @override
  Logic get availableCount => output('availableCount');

  /// High when every index is allocated.
  @override
  Logic get exhausted => output('exhausted');

  /// High when fresh offers are blocked and no retained offer remains.
  @override
  Logic get quiesced => output('quiesced');

  /// One bit per allocation lane retaining a stalled offer.
  @override
  Logic get retainedAllocationLanes => output('retainedAllocationLanes');

  /// One bit per accepted release outside the configured domain.
  @override
  Logic get invalidReleases => output('invalidReleases');

  /// One bit per accepted release of an index already available.
  @override
  Logic get doubleReleases => output('doubleReleases');

  /// One bit per malformed fresh allocation-policy selection.
  @override
  Logic get invalidAllocationSelections =>
      output('invalidAllocationSelections');

  /// Optional demand bits controlling fresh allocation offers.
  late final List<Logic>? allocationRequests;

  /// Optional per-lane masks of eligible global indices.
  late final List<Logic>? allocationMasks;

  /// Optional per-lane withdrawal of retained allocation offers.
  late final List<Logic>? allocationWithdraws;

  /// Creates a multi-lane index pool.
  ///
  /// [allocationGenerator] is instantiated independently for each lane over a
  /// candidate bitmap with earlier offers removed. Its combinational grant
  /// must not depend on the supplied `accepted` signal; that signal is only for
  /// advancing policy state on a clock edge.
  ///
  /// [storageImplementation] optionally backs ownership with a register file.
  /// Retained irrevocable offers remain flops. The default is synthesizable;
  /// [registerFileModelFunctor] selects a simulation-only implementation.
  ReadyValidMultiIndexPool(
      {required Logic clk,
      required Logic reset,
      required Logic quiesce,
      required List<ReadyValidInterface<Logic>> allocations,
      required List<ReadyValidInterface<TagRelease>> releases,
      required ReadyValidInterface<Logic> restore,
      required this.capacity,
      List<int>? initiallyAvailableIndices,
      List<Logic>? allocationRequests,
      List<Logic>? allocationMasks,
      List<Logic>? allocationWithdraws,
      IndexAllocationGenerator allocationGenerator =
          lowestFreeIndexAllocationGenerator,
      this.allocationPolicyName = 'lowestFree',
      this.selectionMode = IndexAllocationSelectionMode.normalized,
      RegisterFileFunctor? storageImplementation,
      super.name = 'ready_valid_multi_index_pool'})
      : indexWidth = max(1, capacity.log2Ceil),
        allocationLaneCount = allocations.length,
        releaseLaneCount = releases.length,
        super(
            definitionName: _multiIndexPoolDefinitionName(
                capacity,
                allocations.length,
                releases.length,
                initiallyAvailableIndices,
                allocationPolicyName,
                allocationRequests != null,
                allocationMasks != null,
                allocationWithdraws != null,
                selectionMode,
                storageImplementation?.identity)) {
    if (allocations.any((allocation) => allocation.data.width != indexWidth) ||
        releases.any((release) => release.data.tag.width != indexWidth) ||
        restore.data.width != capacity) {
      throw ArgumentError(
          'Allocation and release widths must represent every index, and the '
          'restore payload must contain one bit per index.');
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
    // The core checks the number and width of the sidebands it is given.
    this.allocationRequests = allocationRequests == null
        ? null
        : [
            for (final (lane, request) in allocationRequests.indexed)
              addInput('allocationRequest$lane', request, width: request.width),
          ];
    this.allocationMasks = allocationMasks == null
        ? null
        : [
            for (final (lane, mask) in allocationMasks.indexed)
              addInput('allocationMask$lane', mask, width: mask.width),
          ];
    this.allocationWithdraws = allocationWithdraws == null
        ? null
        : [
            for (final (lane, withdraw) in allocationWithdraws.indexed)
              addInput('allocationWithdraw$lane', withdraw,
                  width: withdraw.width),
          ];
    this.allocations = [
      for (var lane = 0; lane < allocationLaneCount; lane++)
        addPairInterfaceFrom(
          IrrevocableReadyValidInterface<Logic>(allocations[lane].data.clone()),
          allocations[lane],
          PairRole.provider,
          uniquify: (original) => 'allocation_${lane}_$original',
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
      for (var lane = 0; lane < allocationLaneCount; lane++)
        Logic(name: '${name}_allocate_$lane')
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
    final core = MultiIndexPool(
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
      allocationRequests: this.allocationRequests,
      allocationMasks: this.allocationMasks,
      allocationWithdraws: this.allocationWithdraws,
      allocationGenerator: allocationGenerator,
      allocationPolicyName: allocationPolicyName,
      selectionMode: selectionMode,
      storageImplementation: storageImplementation,
      name: '${name}_core',
    );

    for (var lane = 0; lane < allocationLaneCount; lane++) {
      final offer = cloneTypedPayload(this.allocations[lane].data);
      connectPackedPayload(offer, core.allocationIndices[lane]);
      ReadyValidEgressAttachmentPolicy<Logic>(coreGatesTransfer: true).attach(
        downstream: this.allocations[lane],
        offerValid: core.allocationValid[lane],
        payload: offer,
        transfer: allocate[lane],
      );
    }
    for (var lane = 0; lane < releaseLaneCount; lane++) {
      // The core takes every release, so the boundary is always ready.
      ReadyValidIngressAttachmentPolicy<TagRelease>(
        supportsSameCycleReplacement: true,
        coreGatesAccept: true,
      ).attach(
        upstream: this.releases[lane],
        canAccept: Const(1),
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
    allocatedMasksAfterAllocationPrefixes = [
      for (var prefix = 0; prefix <= allocationLaneCount; prefix++)
        addOutput('allocatedMaskAfterAllocationPrefix$prefix', width: capacity)
          ..gets(core.allocatedMasksAfterAllocationPrefixes[prefix])
    ];
  }
}
