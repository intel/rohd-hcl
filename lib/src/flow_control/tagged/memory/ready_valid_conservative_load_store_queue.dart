// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_conservative_load_store_queue.dart
// Stateful load/store ordering without unresolved-store speculation.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/memory/conservative_load_store_queue_core.dart';
import 'package:rohd_hcl/src/flow_control/tagged/memory/memory_address_matcher.dart';
import 'package:rohd_hcl/src/flow_control/tagged/memory/older_store_mask_tracker.dart';
import 'package:rohd_hcl/src/flow_control/tagged/memory/store_forward_selector.dart';
import 'package:rohd_hcl/src/flow_control/tagged/memory/tagged_memory.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/storage/register_file.dart';

String _conservativeLoadStoreQueueDefinitionName<MetadataType extends Logic>(
        int loadCount,
        int storeCount,
        int sequenceWidth,
        MemoryQueueRequest<MetadataType> request,
        AllocatedMemoryOperation<MetadataType> allocation,
        Tagged<ConservativeLoadIssue<MetadataType>> loadIssue,
        Tagged<StoreQueueEntry<MetadataType>> storeDrain,
        RegisterFileFunctor? storageImplementation) =>
    'ReadyValidConservativeLoadStoreQueue_L${loadCount}_S${storeCount}_'
    'Q${sequenceWidth}_A${request.access.address.width}_'
    'D${request.data.width}_B${request.access.byteEnable.width}_'
    '${payloadShapesIdentity([request, allocation, loadIssue, storeDrain])}'
    '${storageImplementation == null ? '' : '_'}'
    '${storageImplementation?.identity ?? ''}';

/// Carries [source] into the equally laid out [destination], whose leading
/// metadata may be a packed bridge or a differently named schema.
void _carryEntry(LogicStructure destination, LogicStructure source) {
  connectPackedPayload(
      destination.elements.first, source.elements.first.packed);
  for (var field = 1; field < destination.elements.length; field++) {
    destination.elements[field] <= source.elements[field];
  }
}

/// Ready/valid shell for [ConservativeLoadStoreQueue], a stateful load/store
/// queue with conservative unknown-address ordering.
///
/// A single [request] stream establishes total memory order while load and
/// store slots are allocated independently. Loads wait until every live older
/// store has a resolved address. They then either forward from the youngest
/// fully covering older store or issue to memory when no older store overlaps.
/// Partial overlap and unavailable forwarding data keep the load resident.
///
/// Stores become externally visible only through [storeDrain], and only after
/// an accepted [storeCommit]. The oldest live store gates all younger drains.
/// [loadCancellationMask] and [storeCancellationMask] are accepted only after
/// `quiesce` has stopped new allocation and every retained allocation, issue,
/// and drain output has cleared. Cancellation releases queue slots atomically.
/// {@category Flow Control}
class ReadyValidConservativeLoadStoreQueue<MetadataType extends Logic>
    extends Module {
  /// Number of independently allocated load slots.
  final int loadCount;

  /// Number of independently allocated store slots.
  final int storeCount;

  /// Width of wrapping global and queue-local sequence identities.
  final int sequenceWidth;

  /// Width required to represent every load slot.
  final int loadTagWidth;

  /// Width required to represent every store slot.
  final int storeTagWidth;

  /// Shared ordered load/store request stream.
  late final ReadyValidInterface<MemoryQueueRequest<MetadataType>> request;

  /// Accepted request carrying its allocated queue and sequence identities.
  late final IrrevocableReadyValidInterface<
      AllocatedMemoryOperation<MetadataType>> allocation;

  /// Tagged load-address updates.
  late final ReadyValidInterface<Tagged<MemoryAccess>> loadAddressUpdate;

  /// Tagged store-address updates.
  late final ReadyValidInterface<Tagged<MemoryAccess>> storeAddressUpdate;

  /// Tagged store-data updates.
  late final ReadyValidInterface<Tagged<Logic>> storeDataUpdate;

  /// Releases a completed load slot. If an issue for this tag is retained,
  /// readiness waits for that issue's transfer, which may share the edge.
  /// Present the release tag independently of `ready`.
  late final ReadyValidInterface<TagRelease> loadRelease;

  /// Marks a retired store as architecturally committed.
  late final ReadyValidInterface<TagRelease> storeCommit;

  /// Atomically cancels selected load slots during recovery.
  late final ReadyValidInterface<Logic> loadCancellationMask;

  /// Atomically cancels selected store slots during recovery.
  late final ReadyValidInterface<Logic> storeCancellationMask;

  /// Oldest eligible load selected for forwarding or memory issue.
  late final IrrevocableReadyValidInterface<
      Tagged<ConservativeLoadIssue<MetadataType>>> loadIssue;

  /// Oldest committed store selected for external drain.
  late final IrrevocableReadyValidInterface<
      Tagged<StoreQueueEntry<MetadataType>>> storeDrain;

  /// Current retained load state by physical slot.
  late final List<LoadQueueEntry<MetadataType>> loadEntries;

  /// Current retained store state by physical slot.
  late final List<StoreQueueEntry<MetadataType>> storeEntries;

  /// Per-load older-store dependency tracking.
  late final OlderStoreMaskTracker olderStoreTracker;

  /// One address matcher per load slot.
  late final List<MemoryAddressMatcher> addressMatchers;

  /// One youngest-older forwarding selector per load slot.
  late final List<StoreForwardSelector> forwardSelectors;

  /// One occupied-state bit per load slot.
  Logic get occupiedLoads => output('occupiedLoads');

  /// One occupied-state bit per store slot.
  Logic get occupiedStores => output('occupiedStores');

  /// Number of occupied load slots.
  Logic get loadOccupancy => output('loadOccupancy');

  /// Number of occupied store slots.
  Logic get storeOccupancy => output('storeOccupancy');

  /// Loads blocked by at least one unresolved older store address.
  Logic get unresolvedOlderStoreLoads => output('unresolvedOlderStoreLoads');

  /// Loads blocked by a youngest older store with only partial byte coverage.
  Logic get partialOverlapLoads => output('partialOverlapLoads');

  /// Loads waiting for data from a fully covering older store.
  Logic get forwardingDataWaitLoads => output('forwardingDataWaitLoads');

  /// High after quiesce stops allocation and retained outputs have drained.
  Logic get quiesced => output('quiesced');

  /// High when an accepted load address update has no live target.
  Logic get invalidLoadAddressUpdate => output('invalidLoadAddressUpdate');

  /// High when an accepted store address update has no live target.
  Logic get invalidStoreAddressUpdate => output('invalidStoreAddressUpdate');

  /// High when an accepted store data update has no live target.
  Logic get invalidStoreDataUpdate => output('invalidStoreDataUpdate');

  /// High when an accepted load release has no live target.
  Logic get invalidLoadRelease => output('invalidLoadRelease');

  /// High when an accepted store commit has no live target.
  Logic get invalidStoreCommit => output('invalidStoreCommit');

  /// Requested load cancellation bits without live entries.
  Logic get cancelInactiveLoads => output('cancelInactiveLoads');

  /// Requested store cancellation bits without live entries.
  Logic get cancelInactiveStores => output('cancelInactiveStores');

  /// Creates a scalar-allocation conservative load/store queue.
  ///
  /// [storageImplementation] selects the backing for queue entries, slot
  /// ownership, and per-load older-store masks. The default retains flops.
  ReadyValidConservativeLoadStoreQueue(
      {required Logic clk,
      required Logic reset,
      required Logic quiesce,
      required ReadyValidInterface<MemoryQueueRequest<MetadataType>> request,
      required ReadyValidInterface<AllocatedMemoryOperation<MetadataType>>
          allocation,
      required ReadyValidInterface<Tagged<MemoryAccess>> loadAddressUpdate,
      required ReadyValidInterface<Tagged<MemoryAccess>> storeAddressUpdate,
      required ReadyValidInterface<Tagged<Logic>> storeDataUpdate,
      required ReadyValidInterface<TagRelease> loadRelease,
      required ReadyValidInterface<TagRelease> storeCommit,
      required ReadyValidInterface<Logic> loadCancellationMask,
      required ReadyValidInterface<Logic> storeCancellationMask,
      required ReadyValidInterface<Tagged<ConservativeLoadIssue<MetadataType>>>
          loadIssue,
      required ReadyValidInterface<Tagged<StoreQueueEntry<MetadataType>>>
          storeDrain,
      required this.loadCount,
      required this.storeCount,
      required this.sequenceWidth,
      RegisterFileFunctor? storageImplementation,
      super.name = 'ready_valid_conservative_load_store_queue'})
      : loadTagWidth = max(1, loadCount.log2Ceil),
        storeTagWidth = max(1, storeCount.log2Ceil),
        super(
            definitionName: _conservativeLoadStoreQueueDefinitionName(
                loadCount,
                storeCount,
                sequenceWidth,
                request.data,
                allocation.data,
                loadIssue.data,
                storeDrain.data,
                storageImplementation)) {
    final queueTagWidth = max(loadTagWidth, storeTagWidth);
    final addressWidth = request.data.access.address.width;
    final byteCount = request.data.access.byteEnable.width;
    final dataWidth = request.data.data.width;
    final destinationTagWidth = request.data.destinationTagWidth;
    final loadEntryPrototype = loadIssue.data.data.entry;
    final storeEntryPrototype = storeDrain.data.data;
    if (allocation.data.queueTagWidth != queueTagWidth ||
        allocation.data.sequenceWidth != sequenceWidth ||
        allocation.data.request.width != request.data.width ||
        allocation.data.request.data.width != dataWidth ||
        allocation.data.request.access.address.width != addressWidth ||
        allocation.data.request.access.byteEnable.width != byteCount ||
        allocation.data.request.destinationTagWidth != destinationTagWidth ||
        loadIssue.data.tagWidth != loadTagWidth ||
        loadEntryPrototype.metadata.width != request.data.metadata.width ||
        loadEntryPrototype.address.width != addressWidth ||
        loadEntryPrototype.byteEnable.width != byteCount ||
        loadEntryPrototype.memorySequenceWidth != sequenceWidth ||
        loadEntryPrototype.loadSequenceWidth != sequenceWidth ||
        loadEntryPrototype.destinationTagWidth != destinationTagWidth ||
        loadIssue.data.data.data.width != dataWidth ||
        storeDrain.data.tagWidth != storeTagWidth ||
        storeEntryPrototype.metadata.width != request.data.metadata.width ||
        storeEntryPrototype.data.width != dataWidth ||
        storeEntryPrototype.address.width != addressWidth ||
        storeEntryPrototype.byteEnable.width != byteCount ||
        storeEntryPrototype.memorySequenceWidth != sequenceWidth ||
        storeEntryPrototype.storeSequenceWidth != sequenceWidth) {
      throw ArgumentError(
          'Request, update, output, and queue shapes must match.');
    }
    if ([
      allocation.data.request.metadata,
      loadEntryPrototype.metadata,
      storeEntryPrototype.metadata,
    ].any((metadata) => !rohdPayloadsCompatible(
        [request.data.metadata, metadata],
        ignoreConstantNames: true))) {
      throw ArgumentError('Request and output metadata must be compatible.');
    }
    request.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    allocation.requireConsumerComposableWith(ReadyValidContract.irrevocable,
        providerName: name);
    for (final input in [
      loadAddressUpdate,
      storeAddressUpdate,
      storeDataUpdate,
      loadRelease,
      storeCommit,
      loadCancellationMask,
      storeCancellationMask
    ]) {
      input.requireProviderComposableWith(ReadyValidContract.readyAndValid,
          consumerName: name);
    }
    loadIssue.requireConsumerComposableWith(ReadyValidContract.irrevocable,
        providerName: name);
    storeDrain.requireConsumerComposableWith(ReadyValidContract.irrevocable,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localQuiesce = addInput('quiesce', quiesce);
    this.request = addPairInterface(request, PairRole.consumer,
        uniquify: (original) => 'request_$original');
    this.allocation = addPairInterfaceFrom(
      IrrevocableReadyValidInterface(allocation.data.cloneTyped()),
      allocation,
      PairRole.provider,
      uniquify: (original) => 'allocation_$original',
    );
    this.loadAddressUpdate = addPairInterface(
        loadAddressUpdate, PairRole.consumer,
        uniquify: (original) => 'load_address_update_$original');
    this.storeAddressUpdate = addPairInterface(
        storeAddressUpdate, PairRole.consumer,
        uniquify: (original) => 'store_address_update_$original');
    this.storeDataUpdate = addPairInterface(storeDataUpdate, PairRole.consumer,
        uniquify: (original) => 'store_data_update_$original');
    this.loadRelease = addPairInterface(loadRelease, PairRole.consumer,
        uniquify: (original) => 'load_release_$original');
    this.storeCommit = addPairInterface(storeCommit, PairRole.consumer,
        uniquify: (original) => 'store_commit_$original');
    this.loadCancellationMask = addPairInterface(
        loadCancellationMask, PairRole.consumer,
        uniquify: (original) => 'load_cancellation_mask_$original');
    this.storeCancellationMask = addPairInterface(
        storeCancellationMask, PairRole.consumer,
        uniquify: (original) => 'store_cancellation_mask_$original');
    this.loadIssue = addPairInterfaceFrom(
      IrrevocableReadyValidInterface(loadIssue.data.cloneTyped()),
      loadIssue,
      PairRole.provider,
      uniquify: (original) => 'load_issue_$original',
    );
    this.storeDrain = addPairInterfaceFrom(
      IrrevocableReadyValidInterface(storeDrain.data.cloneTyped()),
      storeDrain,
      PairRole.provider,
      uniquify: (original) => 'store_drain_$original',
    );

    addOutput('occupiedLoads', width: loadCount);
    addOutput('occupiedStores', width: storeCount);
    addOutput('loadOccupancy', width: max(1, (loadCount + 1).log2Ceil));
    addOutput('storeOccupancy', width: max(1, (storeCount + 1).log2Ceil));
    addOutput('unresolvedOlderStoreLoads', width: loadCount);
    addOutput('partialOverlapLoads', width: loadCount);
    addOutput('forwardingDataWaitLoads', width: loadCount);
    addOutput('quiesced');
    addOutput('invalidLoadAddressUpdate');
    addOutput('invalidStoreAddressUpdate');
    addOutput('invalidStoreDataUpdate');
    addOutput('invalidLoadRelease');
    addOutput('invalidStoreCommit');
    addOutput('cancelInactiveLoads', width: loadCount);
    addOutput('cancelInactiveStores', width: storeCount);
    loadEntries = [
      for (var slot = 0; slot < loadCount; slot++)
        addTypedPayloadOutput(this, 'loadEntry$slot', loadEntryPrototype)
    ];
    storeEntries = [
      for (var slot = 0; slot < storeCount; slot++)
        addTypedPayloadOutput(this, 'storeEntry$slot', storeEntryPrototype)
    ];

    final allocate = Logic(name: '${name}_allocate');
    final requestData = cloneTypedPayload(this.request.data);
    final takeAllocation = Logic(name: '${name}_take_allocation');
    final updateLoadAddress = Logic(name: '${name}_update_load_address');
    final loadAddressUpdateData =
        cloneTypedPayload(this.loadAddressUpdate.data);
    final updateStoreAddress = Logic(name: '${name}_update_store_address');
    final storeAddressUpdateData =
        cloneTypedPayload(this.storeAddressUpdate.data);
    final updateStoreData = Logic(name: '${name}_update_store_data');
    final storeDataUpdateData = cloneTypedPayload(this.storeDataUpdate.data);
    final releaseLoad = Logic(name: '${name}_release_load');
    final loadReleaseData = cloneTypedPayload(this.loadRelease.data);
    final commitStore = Logic(name: '${name}_commit_store');
    final storeCommitData = cloneTypedPayload(this.storeCommit.data);
    final cancelLoads = Logic(name: '${name}_cancel_loads');
    final loadCancellationMaskData =
        cloneInterfacePayload(this.loadCancellationMask.data);
    final cancelStores = Logic(name: '${name}_cancel_stores');
    final storeCancellationMaskData =
        cloneInterfacePayload(this.storeCancellationMask.data);
    final takeLoadIssue = Logic(name: '${name}_take_load_issue');
    final takeStoreDrain = Logic(name: '${name}_take_store_drain');
    final core = ConservativeLoadStoreQueue<MetadataType>(
      clk: localClk,
      reset: localReset,
      quiesce: localQuiesce,
      allocate: allocate,
      request: requestData,
      takeAllocation: takeAllocation,
      updateLoadAddress: updateLoadAddress,
      loadAddressUpdate: loadAddressUpdateData,
      updateStoreAddress: updateStoreAddress,
      storeAddressUpdate: storeAddressUpdateData,
      updateStoreData: updateStoreData,
      storeDataUpdate: storeDataUpdateData,
      releaseLoad: releaseLoad,
      loadRelease: loadReleaseData,
      commitStore: commitStore,
      storeCommit: storeCommitData,
      cancelLoads: cancelLoads,
      loadCancellationMask: loadCancellationMaskData,
      cancelStores: cancelStores,
      storeCancellationMask: storeCancellationMaskData,
      takeLoadIssue: takeLoadIssue,
      takeStoreDrain: takeStoreDrain,
      loadCount: loadCount,
      storeCount: storeCount,
      sequenceWidth: sequenceWidth,
      storageImplementation: storageImplementation,
      name: '${name}_core',
    );
    olderStoreTracker = core.olderStoreTracker;
    addressMatchers = core.addressMatchers;
    forwardSelectors = core.forwardSelectors;

    ReadyValidIngressAttachmentPolicy<MemoryQueueRequest<MetadataType>>(
      supportsSameCycleReplacement: true,
      coreGatesAccept: true,
    ).attach(
      upstream: this.request,
      canAccept: core.canAllocate,
      accept: allocate,
      payload: requestData,
    );
    // The core always takes an update or commit.
    ReadyValidIngressAttachmentPolicy<Tagged<MemoryAccess>>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    )
      ..attach(
        upstream: this.loadAddressUpdate,
        canAccept: Const(1),
        accept: updateLoadAddress,
        payload: loadAddressUpdateData,
      )
      ..attach(
        upstream: this.storeAddressUpdate,
        canAccept: Const(1),
        accept: updateStoreAddress,
        payload: storeAddressUpdateData,
      );
    ReadyValidIngressAttachmentPolicy<Tagged<Logic>>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    ).attach(
      upstream: this.storeDataUpdate,
      canAccept: Const(1),
      accept: updateStoreData,
      payload: storeDataUpdateData,
    );
    ReadyValidIngressAttachmentPolicy<TagRelease>(
      supportsSameCycleReplacement: true,
      coreGatesAccept: true,
    ).attach(
      upstream: this.loadRelease,
      canAccept: core.canReleaseLoad,
      accept: releaseLoad,
      payload: loadReleaseData,
    );
    ReadyValidIngressAttachmentPolicy<TagRelease>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    ).attach(
      upstream: this.storeCommit,
      canAccept: Const(1),
      accept: commitStore,
      payload: storeCommitData,
    );
    ReadyValidIngressAttachmentPolicy<Logic>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    )
      ..attach(
        upstream: this.loadCancellationMask,
        canAccept: core.canCancel,
        accept: cancelLoads,
        payload: loadCancellationMaskData,
      )
      ..attach(
        upstream: this.storeCancellationMask,
        canAccept: core.canCancel,
        accept: cancelStores,
        payload: storeCancellationMaskData,
      );

    final allocationOffer = cloneTypedPayload(this.allocation.data);
    _carryEntry(allocationOffer.request, core.allocation.request);
    allocationOffer.queueTag <= core.allocation.queueTag;
    allocationOffer.memorySequence <= core.allocation.memorySequence;
    allocationOffer.queueSequence <= core.allocation.queueSequence;
    ReadyValidEgressAttachmentPolicy<AllocatedMemoryOperation<MetadataType>>(
      coreGatesTransfer: true,
    ).attach(
      downstream: this.allocation,
      offerValid: core.allocationValid,
      payload: allocationOffer,
      transfer: takeAllocation,
    );
    final loadIssueOffer = cloneTypedPayload(this.loadIssue.data);
    _carryEntry(loadIssueOffer.data.entry, core.loadIssue.data.entry);
    loadIssueOffer.data.data <= core.loadIssue.data.data;
    loadIssueOffer.data.forwarded <= core.loadIssue.data.forwarded;
    loadIssueOffer.tag <= core.loadIssue.tag;
    ReadyValidEgressAttachmentPolicy<
        Tagged<ConservativeLoadIssue<MetadataType>>>(
      coreGatesTransfer: true,
    ).attach(
      downstream: this.loadIssue,
      offerValid: core.loadIssueValid,
      payload: loadIssueOffer,
      transfer: takeLoadIssue,
    );
    final storeDrainOffer = cloneTypedPayload(this.storeDrain.data);
    _carryEntry(storeDrainOffer.data, core.storeDrain.data);
    storeDrainOffer.tag <= core.storeDrain.tag;
    ReadyValidEgressAttachmentPolicy<Tagged<StoreQueueEntry<MetadataType>>>(
      coreGatesTransfer: true,
    ).attach(
      downstream: this.storeDrain,
      offerValid: core.storeDrainValid,
      payload: storeDrainOffer,
      transfer: takeStoreDrain,
    );

    for (var slot = 0; slot < loadCount; slot++) {
      _carryEntry(loadEntries[slot], core.loadEntries[slot]);
    }
    for (var slot = 0; slot < storeCount; slot++) {
      _carryEntry(storeEntries[slot], core.storeEntries[slot]);
    }
    occupiedLoads <= core.occupiedLoads;
    occupiedStores <= core.occupiedStores;
    loadOccupancy <= core.loadOccupancy;
    storeOccupancy <= core.storeOccupancy;
    unresolvedOlderStoreLoads <= core.unresolvedOlderStoreLoads;
    partialOverlapLoads <= core.partialOverlapLoads;
    forwardingDataWaitLoads <= core.forwardingDataWaitLoads;
    quiesced <= core.quiesced;
    invalidLoadAddressUpdate <= core.invalidLoadAddressUpdate;
    invalidStoreAddressUpdate <= core.invalidStoreAddressUpdate;
    invalidStoreDataUpdate <= core.invalidStoreDataUpdate;
    invalidLoadRelease <= core.invalidLoadRelease;
    invalidStoreCommit <= core.invalidStoreCommit;
    cancelInactiveLoads <= core.cancelInactiveLoads;
    cancelInactiveStores <= core.cancelInactiveStores;
  }
}
