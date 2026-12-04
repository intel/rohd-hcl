// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// conservative_load_store_queue_core.dart
// Protocol-neutral conservative load/store ordering state and actions.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/allocation/ready_valid_multi_index_pool.dart';
import 'package:rohd_hcl/src/flow_control/tagged/memory/load_store_queue_policy.dart';
import 'package:rohd_hcl/src/flow_control/tagged/memory/memory_address_matcher.dart';
import 'package:rohd_hcl/src/flow_control/tagged/memory/older_store_mask_tracker.dart';
import 'package:rohd_hcl/src/flow_control/tagged/memory/store_forward_selector.dart';
import 'package:rohd_hcl/src/flow_control/tagged/memory/tagged_memory.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/storage/register_file.dart';
import 'package:rohd_hcl/src/memory/storage/register_file_bank.dart';

/// Orders loads and stores without unresolved-store speculation.
///
/// The parent drives one-bit actions with their payloads. Each action is
/// taken only while its condition is high.
///
/// `allocate` admits `request` while [canAllocate] is high. It establishes
/// total memory order, claims a free load or store slot, and on the
/// next cycle offers the request with its identities on [allocation] while
/// [allocationValid] is high. `takeAllocation` consumes that notification,
/// which is retained until taken. A further request is admitted only when the
/// notification is empty or taken on that edge, so [canAllocate] depends
/// combinationally on `takeAllocation`. It also depends on `request.isStore`,
/// which selects the slot pool; on `releaseLoad` and `takeStoreDrain`, which
/// can free the claimed slot on that edge; on `quiesce`; and on `cancelLoads`
/// and `cancelStores`, because an offered cancellation blocks allocation
/// whether or not it is taken.
///
/// `updateLoadAddress`, `updateStoreAddress`, `updateStoreData`,
/// and `commitStore` are always taken. `releaseLoad` is taken only while
/// [canReleaseLoad] is high: no issue for that slot is stalled. A taken action
/// without a live target changes no state and raises its `invalid` status.
///
/// A load waits until every live older store has a resolved address. The
/// oldest eligible load is then captured into [loadIssue], either forwarding
/// from the youngest fully covering older store or issuing to memory when no
/// older store overlaps. Partial overlap and unavailable forwarding data keep
/// the load resident. The oldest live store is captured into [storeDrain] only
/// after it is committed with resolved address and data, so it gates every
/// younger store. Both offers are registered and retained until
/// `takeLoadIssue` or `takeStoreDrain`. Neither is captured while `quiesce` is
/// high or a cancellation is offered. Taking a load issue marks the load
/// executed; taking a store drain frees its slot.
///
/// `cancelLoads` and `cancelStores` are taken only while [canCancel] is high:
/// `quiesce` is high and no allocation, load issue, or store drain is
/// retained. A taken cancellation frees every masked slot atomically.
///
/// An allocation may reuse a slot freed on that edge by `releaseLoad` or
/// `takeStoreDrain`. Updates and commits target the old occupancy; a mutation
/// to a slot being freed is invalid, regardless of immediate reuse. A load
/// being released cannot be newly captured for issue. If a taken issue and
/// release share an edge, no execution state is written to the freed or
/// replacement entry. Cancellation wins over other state changes.
///
/// Synchronous `reset` empties both queues, clears the retained offers, and
/// restarts all sequences at zero.
/// {@category Flow Control}
class ConservativeLoadStoreQueue<MetadataType extends Logic> extends Module {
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

  /// High when the offered `request` can be admitted.
  Logic get canAllocate => output('canAllocate');

  /// High when `releaseLoad` is not blocked by a stalled issue of its tag.
  ///
  /// Depends on the release tag and, for a retained issue of that tag, on
  /// `takeLoadIssue`. An unrelated tag does not wait for the issue.
  Logic get canReleaseLoad => output('canReleaseLoad');

  /// High while [allocation] retains an admitted request's identities.
  Logic get allocationValid => output('allocationValid');

  /// Admitted request with its queue and sequence identities, meaningful
  /// while [allocationValid] is high.
  late final AllocatedMemoryOperation<MetadataType> allocation;

  /// High when a load or store cancellation can be taken.
  Logic get canCancel => output('canCancel');

  /// High while [loadIssue] retains a selected load.
  Logic get loadIssueValid => output('loadIssueValid');

  /// Oldest eligible load selected for forwarding or memory issue,
  /// meaningful while [loadIssueValid] is high.
  late final Tagged<ConservativeLoadIssue<MetadataType>> loadIssue;

  /// High while [storeDrain] retains a selected store.
  Logic get storeDrainValid => output('storeDrainValid');

  /// Oldest committed store selected for external drain, meaningful while
  /// [storeDrainValid] is high.
  late final Tagged<StoreQueueEntry<MetadataType>> storeDrain;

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

  /// High when `updateLoadAddress` has no live target.
  Logic get invalidLoadAddressUpdate => output('invalidLoadAddressUpdate');

  /// High when `updateStoreAddress` has no live target.
  Logic get invalidStoreAddressUpdate => output('invalidStoreAddressUpdate');

  /// High when `updateStoreData` has no live target.
  Logic get invalidStoreDataUpdate => output('invalidStoreDataUpdate');

  /// High when `releaseLoad` has no live target.
  Logic get invalidLoadRelease => output('invalidLoadRelease');

  /// High when `commitStore` has no live target.
  Logic get invalidStoreCommit => output('invalidStoreCommit');

  /// Load cancellation bits taken without live entries.
  Logic get cancelInactiveLoads => output('cancelInactiveLoads');

  /// Store cancellation bits taken without live entries.
  Logic get cancelInactiveStores => output('cancelInactiveStores');

  /// Creates a scalar-allocation conservative load/store queue driven by
  /// explicit actions.
  ///
  /// Every output schema is derived from [request]. [storageImplementation]
  /// selects the backing for queue entries, slot ownership, and per-load
  /// older-store masks. The default retains flops.
  ConservativeLoadStoreQueue(
      {required Logic clk,
      required Logic reset,
      required Logic quiesce,
      required Logic allocate,
      required MemoryQueueRequest<MetadataType> request,
      required Logic takeAllocation,
      required Logic updateLoadAddress,
      required Tagged<MemoryAccess> loadAddressUpdate,
      required Logic updateStoreAddress,
      required Tagged<MemoryAccess> storeAddressUpdate,
      required Logic updateStoreData,
      required Tagged<Logic> storeDataUpdate,
      required Logic releaseLoad,
      required TagRelease loadRelease,
      required Logic commitStore,
      required TagRelease storeCommit,
      required Logic cancelLoads,
      required Logic loadCancellationMask,
      required Logic cancelStores,
      required Logic storeCancellationMask,
      required Logic takeLoadIssue,
      required Logic takeStoreDrain,
      required this.loadCount,
      required this.storeCount,
      required this.sequenceWidth,
      RegisterFileFunctor? storageImplementation,
      super.name = 'conservative_load_store_queue'})
      : loadTagWidth = max(1, loadCount.log2Ceil),
        storeTagWidth = max(1, storeCount.log2Ceil),
        super(
            definitionName: 'ConservativeLoadStoreQueue_'
                'L${loadCount}_S${storeCount}_Q${sequenceWidth}_'
                'A${request.access.address.width}_D${request.data.width}_'
                'B${request.access.byteEnable.width}_'
                '${payloadShapeIdentity(request)}'
                '${storageImplementation == null ? '' : '_'}'
                '${storageImplementation?.identity ?? ''}') {
    if (loadCount < 1 || storeCount < 1 || sequenceWidth < 2) {
      throw ArgumentError(
          'Queue capacities and sequence width must be positive.');
    }
    if (loadCount + storeCount >= (1 << (sequenceWidth - 1))) {
      throw ArgumentError.value(
          sequenceWidth,
          'sequenceWidth',
          'The total live memory window must fit in less than half the '
              'wrapping sequence space.');
    }
    final queueTagWidth = max(loadTagWidth, storeTagWidth);
    final addressWidth = request.access.address.width;
    final byteCount = request.access.byteEnable.width;
    final dataWidth = request.data.width;
    if (loadAddressUpdate.tagWidth != loadTagWidth ||
        loadAddressUpdate.data.address.width != addressWidth ||
        loadAddressUpdate.data.byteEnable.width != byteCount ||
        storeAddressUpdate.tagWidth != storeTagWidth ||
        storeAddressUpdate.data.address.width != addressWidth ||
        storeAddressUpdate.data.byteEnable.width != byteCount ||
        storeDataUpdate.tagWidth != storeTagWidth ||
        storeDataUpdate.data.width != dataWidth ||
        loadRelease.tagWidth != loadTagWidth ||
        storeCommit.tagWidth != storeTagWidth ||
        loadCancellationMask.width != loadCount ||
        storeCancellationMask.width != storeCount) {
      throw ArgumentError('Request, update, and queue shapes must match.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localQuiesce = addInput('quiesce', quiesce);
    final localAllocate = addInput('allocate', allocate);
    final localRequest = addTypedInput('request', request);
    final localTakeAllocation = addInput('takeAllocation', takeAllocation);
    final localUpdateLoadAddress =
        addInput('updateLoadAddress', updateLoadAddress);
    final localLoadAddressUpdate =
        addTypedInput('loadAddressUpdate', loadAddressUpdate);
    final localUpdateStoreAddress =
        addInput('updateStoreAddress', updateStoreAddress);
    final localStoreAddressUpdate =
        addTypedInput('storeAddressUpdate', storeAddressUpdate);
    final localUpdateStoreData = addInput('updateStoreData', updateStoreData);
    final localStoreDataUpdate =
        addTypedInput('storeDataUpdate', storeDataUpdate);
    final localReleaseLoad = addInput('releaseLoad', releaseLoad);
    final localLoadRelease = addTypedInput('loadRelease', loadRelease);
    final localCommitStore = addInput('commitStore', commitStore);
    final localStoreCommit = addTypedInput('storeCommit', storeCommit);
    final localCancelLoads = addInput('cancelLoads', cancelLoads);
    final localLoadCancellationMask = addInput(
        'loadCancellationMask', loadCancellationMask,
        width: loadCount);
    final localCancelStores = addInput('cancelStores', cancelStores);
    final localStoreCancellationMask = addInput(
        'storeCancellationMask', storeCancellationMask,
        width: storeCount);
    final localTakeLoadIssue = addInput('takeLoadIssue', takeLoadIssue);
    final localTakeStoreDrain = addInput('takeStoreDrain', takeStoreDrain);

    final loadEntryPrototype = LoadQueueEntry<MetadataType>(
        localRequest.metadata.cloneTyped(),
        addressWidth: addressWidth,
        byteCount: byteCount,
        memorySequenceWidth: sequenceWidth,
        loadSequenceWidth: sequenceWidth,
        destinationTagWidth: localRequest.destinationTagWidth);
    final storeEntryPrototype = StoreQueueEntry<MetadataType>(
        localRequest.metadata.cloneTyped(),
        dataWidth: dataWidth,
        addressWidth: addressWidth,
        byteCount: byteCount,
        memorySequenceWidth: sequenceWidth,
        storeSequenceWidth: sequenceWidth);

    addOutput('canAllocate');
    addOutput('allocationValid');
    allocation = addTypedPayloadOutput(
        this,
        'allocation',
        AllocatedMemoryOperation<MetadataType>(localRequest.cloneTyped(),
            queueTagWidth: queueTagWidth, sequenceWidth: sequenceWidth));
    addOutput('canCancel');
    addOutput('loadIssueValid');
    loadIssue = addTypedPayloadOutput(
        this,
        'loadIssue',
        Tagged<ConservativeLoadIssue<MetadataType>>(
            ConservativeLoadIssue<MetadataType>(loadEntryPrototype.cloneTyped(),
                dataWidth: dataWidth),
            tagWidth: loadTagWidth));
    addOutput('storeDrainValid');
    storeDrain = addTypedPayloadOutput(
        this,
        'storeDrain',
        Tagged<StoreQueueEntry<MetadataType>>(storeEntryPrototype.cloneTyped(),
            tagWidth: storeTagWidth));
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

    final storedLoads = [
      for (var slot = 0; slot < loadCount; slot++)
        loadEntryPrototype.cloneTyped(name: '${name}_load_$slot')
    ];
    final storedStores = [
      for (var slot = 0; slot < storeCount; slot++)
        storeEntryPrototype.cloneTyped(name: '${name}_store_$slot')
    ];
    loadEntries = [
      for (var slot = 0; slot < loadCount; slot++)
        addTypedPayloadOutput(this, 'loadEntry$slot', loadEntryPrototype)
    ];
    storeEntries = [
      for (var slot = 0; slot < storeCount; slot++)
        addTypedPayloadOutput(this, 'storeEntry$slot', storeEntryPrototype)
    ];
    for (var slot = 0; slot < loadCount; slot++) {
      loadEntries[slot] <= storedLoads[slot];
    }
    for (var slot = 0; slot < storeCount; slot++) {
      storeEntries[slot] <= storedStores[slot];
    }

    final loadSlot =
        ReadyAndValidInterface(Logic(name: 'loadSlot', width: loadTagWidth));
    final storeSlot =
        ReadyAndValidInterface(Logic(name: 'storeSlot', width: storeTagWidth));
    final loadPoolReleases = [
      for (var lane = 0; lane <= loadCount; lane++)
        ReadyAndValidInterface(
            TagRelease(tagWidth: loadTagWidth, name: 'loadPoolRelease$lane'))
    ];
    final storePoolReleases = [
      for (var lane = 0; lane <= storeCount; lane++)
        ReadyAndValidInterface(
            TagRelease(tagWidth: storeTagWidth, name: 'storePoolRelease$lane'))
    ];
    final loadPoolRestore = ReadyThenValidInterface(
        Logic(name: 'loadPoolRestore', width: loadCount));
    final storePoolRestore = ReadyThenValidInterface(
        Logic(name: 'storePoolRestore', width: storeCount));
    loadPoolRestore.valid <= Const(0);
    loadPoolRestore.data <= Const(0, width: loadCount);
    storePoolRestore.valid <= Const(0);
    storePoolRestore.data <= Const(0, width: storeCount);
    final loadPool = ReadyValidMultiIndexPool(
        clk: localClk,
        reset: localReset,
        quiesce: localQuiesce,
        allocations: [loadSlot],
        releases: loadPoolReleases,
        restore: loadPoolRestore,
        capacity: loadCount,
        storageImplementation: storageImplementation,
        name: 'load_slot_pool');
    final storePool = ReadyValidMultiIndexPool(
        clk: localClk,
        reset: localReset,
        quiesce: localQuiesce,
        allocations: [storeSlot],
        releases: storePoolReleases,
        restore: storePoolRestore,
        capacity: storeCount,
        storageImplementation: storageImplementation,
        name: 'store_slot_pool');

    final memorySequence =
        Logic(name: '${name}_memory_sequence', width: sequenceWidth);
    final loadSequence =
        Logic(name: '${name}_load_sequence', width: sequenceWidth);
    final storeSequence =
        Logic(name: '${name}_store_sequence', width: sequenceWidth);
    final cancellationOffered = (localCancelLoads | localCancelStores)
        .named('${name}_cancellation_offered');
    final allocationAllowed = (~localQuiesce & ~cancellationOffered)
        .named('${name}_allocation_allowed');
    final selectedSlotValid =
        mux(localRequest.isStore, storeSlot.valid, loadSlot.valid);
    final selectedQueueTag = mux(
        localRequest.isStore,
        storeSlot.data.zeroExtend(queueTagWidth),
        loadSlot.data.zeroExtend(queueTagWidth));
    final selectedQueueSequence =
        mux(localRequest.isStore, storeSequence, loadSequence);
    final proposedAllocation =
        allocation.cloneTyped(name: '${name}_proposed_allocation');
    proposedAllocation.request <= localRequest;
    proposedAllocation.queueTag <= selectedQueueTag;
    proposedAllocation.memorySequence <= memorySequence;
    proposedAllocation.queueSequence <= selectedQueueSequence;
    final retainedAllocation =
        allocation.cloneTyped(name: '${name}_retained_allocation');
    final allocationBusy = Logic(name: '${name}_allocation_busy');
    final acceptedAllocation = (localTakeAllocation & allocationBusy)
        .named('${name}_allocation_accepted');
    final allocationSlotAvailable = (~allocationBusy | acceptedAllocation)
        .named('${name}_allocation_slot_available');
    allocationValid <= allocationBusy;
    allocation <= retainedAllocation;
    canAllocate <=
        allocationSlotAvailable & allocationAllowed & selectedSlotValid;
    loadSlot.ready <=
        localAllocate &
            ~localRequest.isStore &
            allocationSlotAvailable &
            allocationAllowed;
    storeSlot.ready <=
        localAllocate &
            localRequest.isStore &
            allocationSlotAvailable &
            allocationAllowed;
    final acceptedRequest =
        (canAllocate & localAllocate).named('${name}_request_accepted');
    final acceptedLoadAllocation = (acceptedRequest & ~localRequest.isStore)
        .named('${name}_load_allocation_accepted');
    final acceptedStoreAllocation = (acceptedRequest & localRequest.isStore)
        .named('${name}_store_allocation_accepted');

    final proposedLoad =
        loadEntryPrototype.cloneTyped(name: '${name}_proposed_load');
    proposedLoad.metadata <= localRequest.metadata;
    proposedLoad.address <= localRequest.access.address;
    proposedLoad.byteEnable <= localRequest.access.byteEnable;
    proposedLoad.memorySequence <= memorySequence;
    proposedLoad.loadSequence <= loadSequence;
    proposedLoad.destinationTag <= localRequest.destinationTag;
    proposedLoad.addressValid <= localRequest.addressValid;
    proposedLoad.executed <= Const(0);
    proposedLoad.waitingForMiss <= Const(0);
    final proposedStore =
        storeEntryPrototype.cloneTyped(name: '${name}_proposed_store');
    proposedStore.metadata <= localRequest.metadata;
    proposedStore.data <= localRequest.data;
    proposedStore.address <= localRequest.access.address;
    proposedStore.byteEnable <= localRequest.access.byteEnable;
    proposedStore.memorySequence <= memorySequence;
    proposedStore.storeSequence <= storeSequence;
    proposedStore.addressValid <= localRequest.addressValid;
    proposedStore.dataValid <= localRequest.dataValid;
    proposedStore.committed <= Const(0);
    proposedStore.draining <= Const(0);

    Logic inRange(Logic tag, int count, String operation) =>
        count == (1 << tag.width)
            ? Const(1)
            : tag
                .lt(Const(count, width: tag.width))
                .named('${name}_${operation}_in_range');
    Logic selectOccupied(Logic occupied, Logic tag) {
      var selected = occupied[occupied.width - 1];
      for (var slot = occupied.width - 2; slot >= 0; slot--) {
        selected = mux(tag.eq(slot), occupied[slot], selected);
      }
      return selected;
    }

    final loadTrackerAllocation =
        ReadyAndValidInterface(Logic(width: loadTagWidth));
    final storeTrackerAllocation =
        ReadyAndValidInterface(Logic(width: storeTagWidth));
    final loadTrackerRelease =
        ReadyAndValidInterface(TagRelease(tagWidth: loadTagWidth));
    final storeTrackerRelease =
        ReadyAndValidInterface(TagRelease(tagWidth: storeTagWidth));
    final loadTrackerCancellation =
        ReadyAndValidInterface(Logic(width: loadCount));
    final storeTrackerCancellation =
        ReadyAndValidInterface(Logic(width: storeCount));
    final retainedLoadIssue =
        loadIssue.cloneTyped(name: '${name}_retained_load_issue');
    final loadIssueBusy = Logic(name: '${name}_load_issue_busy');
    final acceptedLoadIssue = (localTakeLoadIssue & loadIssueBusy)
        .named('${name}_load_issue_accepted');
    final retainedStoreDrain =
        storeDrain.cloneTyped(name: '${name}_retained_store_drain');
    final storeDrainBusy = Logic(name: '${name}_store_drain_busy');
    final acceptedStoreDrain = (localTakeStoreDrain & storeDrainBusy)
        .named('${name}_store_drain_accepted');
    final releaseMatchesIssue = localLoadRelease.tag.eq(retainedLoadIssue.tag);
    addOutput('canReleaseLoad') <=
        ~(loadIssueBusy & releaseMatchesIssue & ~localTakeLoadIssue);
    final acceptedLoadRelease = localReleaseLoad & canReleaseLoad;
    final validLoadRelease = acceptedLoadRelease &
        inRange(localLoadRelease.tag, loadCount, 'load_release') &
        selectOccupied(loadPool.allocatedMask, localLoadRelease.tag);
    Logic releasingLoad(Logic tag) =>
        validLoadRelease & localLoadRelease.tag.eq(tag);
    Logic liveStoreForMutation(Logic tag, String action) =>
        inRange(tag, storeCount, action) &
        selectOccupied(storePool.allocatedMask, tag) &
        ~(acceptedStoreDrain & retainedStoreDrain.tag.eq(tag));
    final validLoadAddressUpdate = localUpdateLoadAddress &
        inRange(localLoadAddressUpdate.tag, loadCount, 'load_address') &
        selectOccupied(loadPool.allocatedMask, localLoadAddressUpdate.tag) &
        ~releasingLoad(localLoadAddressUpdate.tag);
    final validStoreAddressUpdate = localUpdateStoreAddress &
        liveStoreForMutation(localStoreAddressUpdate.tag, 'store_address');
    final validStoreDataUpdate = localUpdateStoreData &
        liveStoreForMutation(localStoreDataUpdate.tag, 'store_data');
    final validStoreCommit = localCommitStore &
        liveStoreForMutation(localStoreCommit.tag, 'store_commit');
    invalidLoadAddressUpdate <=
        localUpdateLoadAddress & ~validLoadAddressUpdate;
    invalidStoreAddressUpdate <=
        localUpdateStoreAddress & ~validStoreAddressUpdate;
    invalidStoreDataUpdate <= localUpdateStoreData & ~validStoreDataUpdate;
    invalidLoadRelease <= acceptedLoadRelease & ~validLoadRelease;
    invalidStoreCommit <= localCommitStore & ~validStoreCommit;

    final cancellationReady =
        (localQuiesce & ~allocationBusy & ~loadIssueBusy & ~storeDrainBusy)
            .named('${name}_cancellation_ready');
    canCancel <= cancellationReady;
    quiesced <= cancellationReady;
    final acceptedLoadCancellation = (canCancel & localCancelLoads)
        .named('${name}_load_cancellation_accepted');
    final acceptedStoreCancellation = (canCancel & localCancelStores)
        .named('${name}_store_cancellation_accepted');
    loadTrackerAllocation.valid <= acceptedLoadAllocation;
    loadTrackerAllocation.data <= loadSlot.data;
    storeTrackerAllocation.valid <= acceptedStoreAllocation;
    storeTrackerAllocation.data <= storeSlot.data;
    loadTrackerRelease.valid <= validLoadRelease;
    loadTrackerRelease.data.tag <= localLoadRelease.tag;
    loadTrackerCancellation.valid <= acceptedLoadCancellation;
    loadTrackerCancellation.data <= localLoadCancellationMask;
    storeTrackerCancellation.valid <= acceptedStoreCancellation;
    storeTrackerCancellation.data <= localStoreCancellationMask;
    olderStoreTracker = OlderStoreMaskTracker(
        clk: localClk,
        reset: localReset,
        storageImplementation: storageImplementation,
        storeAllocation: storeTrackerAllocation,
        storeRelease: storeTrackerRelease,
        loadAllocation: loadTrackerAllocation,
        loadRelease: loadTrackerRelease,
        storeCancellationMask: storeTrackerCancellation,
        loadCancellationMask: loadTrackerCancellation,
        selectedLoad: Const(0, width: loadTagWidth),
        storeCount: storeCount,
        loadCount: loadCount,
        name: 'lsq_older_store_masks');

    final policy = LoadStoreQueuePolicy(
        occupiedLoads: loadPool.allocatedMask,
        occupiedStores: storePool.allocatedMask,
        loadEntries: storedLoads,
        storeEntries: storedStores,
        storeCandidateMasks: olderStoreTracker.loadOlderStoreMasks,
        maximumLiveEntries: loadCount + storeCount,
        name: 'lsq_policy');
    addressMatchers = policy.addressMatchers;
    forwardSelectors = policy.forwardSelectors;
    unresolvedOlderStoreLoads <= policy.unresolvedOlderStoreLoads;
    partialOverlapLoads <= policy.partialOverlapLoads;
    forwardingDataWaitLoads <= policy.forwardingDataWaitLoads;
    final proposedLoadIssue =
        loadIssue.cloneTyped(name: '${name}_proposed_load_issue');
    proposedLoadIssue.tag <= policy.selectedLoadTag;
    proposedLoadIssue.data <= policy.selectedLoad;
    final captureLoadIssue = ~loadIssueBusy &
        ~localQuiesce &
        ~cancellationOffered &
        policy.selectedLoadValid &
        ~releasingLoad(policy.selectedLoadTag);
    loadIssueValid <= loadIssueBusy;
    loadIssue <= retainedLoadIssue;

    final proposedStoreDrain =
        storeDrain.cloneTyped(name: '${name}_proposed_store_drain');
    proposedStoreDrain.tag <= policy.selectedStoreTag;
    for (var field = 0;
        field < proposedStoreDrain.data.elements.length;
        field++) {
      proposedStoreDrain.data.elements[field] <=
          (identical(proposedStoreDrain.data.elements[field],
                  proposedStoreDrain.data.draining)
              ? Const(1)
              : policy.selectedStore.elements[field]);
    }
    final captureStoreDrain = ~storeDrainBusy &
        ~localQuiesce &
        ~cancellationOffered &
        policy.selectedStoreValid;
    storeDrainValid <= storeDrainBusy;
    storeDrain <= retainedStoreDrain;
    storeTrackerRelease.valid <= acceptedStoreDrain;
    storeTrackerRelease.data.tag <= retainedStoreDrain.tag;

    cancelInactiveLoads <= olderStoreTracker.cancelInactiveLoads;
    cancelInactiveStores <= olderStoreTracker.cancelInactiveStores;

    loadPoolReleases.first.valid <= validLoadRelease;
    loadPoolReleases.first.data.tag <= localLoadRelease.tag;
    for (var load = 0; load < loadCount; load++) {
      loadPoolReleases[load + 1].valid <=
          acceptedLoadCancellation &
              localLoadCancellationMask[load] &
              loadPool.allocatedMask[load];
      loadPoolReleases[load + 1].data.tag <= Const(load, width: loadTagWidth);
    }
    storePoolReleases.first.valid <= acceptedStoreDrain;
    storePoolReleases.first.data.tag <= retainedStoreDrain.tag;
    for (var store = 0; store < storeCount; store++) {
      storePoolReleases[store + 1].valid <=
          acceptedStoreCancellation &
              localStoreCancellationMask[store] &
              storePool.allocatedMask[store];
      storePoolReleases[store + 1].data.tag <=
          Const(store, width: storeTagWidth);
    }

    occupiedLoads <= loadPool.allocatedMask;
    occupiedStores <= storePool.allocatedMask;
    loadOccupancy <= loadPool.allocatedCount;
    storeOccupancy <= storePool.allocatedCount;

    final nextLoads = storageImplementation == null
        ? storedLoads
        : [for (final entry in storedLoads) entry.cloneTyped()];
    final nextStores = storageImplementation == null
        ? storedStores
        : [for (final entry in storedStores) entry.cloneTyped()];
    final loadStateActions = <Conditional>[
      for (var load = 0; load < loadCount; load++) ...[
        If(validLoadRelease & localLoadRelease.tag.eq(load),
            then: [nextLoads[load] < 0]),
        If(acceptedLoadAllocation & loadSlot.data.eq(load),
            then: [nextLoads[load] < proposedLoad]),
        If(validLoadAddressUpdate & localLoadAddressUpdate.tag.eq(load), then: [
          nextLoads[load].address < localLoadAddressUpdate.data.address,
          nextLoads[load].byteEnable < localLoadAddressUpdate.data.byteEnable,
          nextLoads[load].addressValid < 1
        ]),
        If(
            acceptedLoadIssue &
                retainedLoadIssue.tag.eq(load) &
                ~(validLoadRelease & releaseMatchesIssue),
            then: [
              nextLoads[load].executed < 1,
              nextLoads[load].waitingForMiss < ~retainedLoadIssue.data.forwarded
            ]),
        If(acceptedLoadCancellation & localLoadCancellationMask[load],
            then: [nextLoads[load] < 0])
      ],
    ];
    final storeStateActions = <Conditional>[
      for (var store = 0; store < storeCount; store++) ...[
        If(acceptedStoreDrain & retainedStoreDrain.tag.eq(store),
            then: [nextStores[store] < 0]),
        If(acceptedStoreAllocation & storeSlot.data.eq(store),
            then: [nextStores[store] < proposedStore]),
        If(captureStoreDrain & policy.selectedStoreTag.eq(store),
            then: [nextStores[store].draining < 1]),
        If(validStoreAddressUpdate & localStoreAddressUpdate.tag.eq(store),
            then: [
              nextStores[store].address < localStoreAddressUpdate.data.address,
              nextStores[store].byteEnable <
                  localStoreAddressUpdate.data.byteEnable,
              nextStores[store].addressValid < 1
            ]),
        If(validStoreDataUpdate & localStoreDataUpdate.tag.eq(store), then: [
          nextStores[store].data < localStoreDataUpdate.data,
          nextStores[store].dataValid < 1
        ]),
        If(validStoreCommit & localStoreCommit.tag.eq(store),
            then: [nextStores[store].committed < 1]),
        If(acceptedStoreCancellation & localStoreCancellationMask[store],
            then: [nextStores[store] < 0])
      ]
    ];
    Sequential(localClk, reset: localReset, resetValues: {
      memorySequence: 0,
      loadSequence: 0,
      storeSequence: 0,
      allocationBusy: 0,
      retainedAllocation: 0,
      loadIssueBusy: 0,
      retainedLoadIssue: 0,
      storeDrainBusy: 0,
      retainedStoreDrain: 0,
      if (storageImplementation == null) ...{
        for (final load in storedLoads) load: 0,
        for (final store in storedStores) store: 0,
      }
    }, [
      If(acceptedRequest, then: [
        memorySequence < memorySequence + Const(1, width: sequenceWidth)
      ]),
      If(acceptedRequest, then: [
        allocationBusy < 1,
        retainedAllocation < proposedAllocation
      ], orElse: [
        If(acceptedAllocation, then: [allocationBusy < 0])
      ]),
      If(acceptedLoadAllocation,
          then: [loadSequence < loadSequence + Const(1, width: sequenceWidth)]),
      If(acceptedStoreAllocation, then: [
        storeSequence < storeSequence + Const(1, width: sequenceWidth)
      ]),
      If(captureLoadIssue,
          then: [loadIssueBusy < 1, retainedLoadIssue < proposedLoadIssue]),
      If(acceptedLoadIssue, then: [loadIssueBusy < 0]),
      If(captureStoreDrain,
          then: [storeDrainBusy < 1, retainedStoreDrain < proposedStoreDrain]),
      If(acceptedStoreDrain, then: [storeDrainBusy < 0]),
      if (storageImplementation == null) ...[
        ...loadStateActions,
        ...storeStateActions,
      ]
    ]);
    if (storageImplementation != null) {
      Combinational([
        for (var slot = 0; slot < loadCount; slot++)
          nextLoads[slot] < storedLoads[slot],
        ...loadStateActions,
      ]);
      Combinational([
        for (var slot = 0; slot < storeCount; slot++)
          nextStores[slot] < storedStores[slot],
        ...storeStateActions,
      ]);
      connectRegisterFileBank(
        clk: localClk,
        reset: localReset,
        current: storedLoads,
        next: nextLoads,
        resetValues: List.filled(loadCount,
            LogicValue.filled(storedLoads.first.width, LogicValue.zero)),
        implementation: storageImplementation,
        name: '${name}_load_storage',
      );
      connectRegisterFileBank(
        clk: localClk,
        reset: localReset,
        current: storedStores,
        next: nextStores,
        resetValues: List.filled(storeCount,
            LogicValue.filled(storedStores.first.width, LogicValue.zero)),
        implementation: storageImplementation,
        name: '${name}_store_storage',
      );
    }
  }
}
