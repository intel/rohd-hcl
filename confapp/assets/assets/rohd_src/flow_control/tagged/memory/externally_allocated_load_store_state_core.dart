// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// externally_allocated_load_store_state_core.dart
// Protocol-neutral load/store state for externally allocated identities.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/tagged/memory/tagged_memory.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Owns load/store state for queue identities allocated by another component.
///
/// Allocation policy is external: the parent names each entry by its queue
/// tag, and every action addresses its entry directly.
///
/// - `allocate` is taken only while [canAllocate] is high. It populates the
///   load or store entry named by the `allocation` queue tag, as selected by
///   the request's store flag. A tag that is out of range or already occupied
///   raises [invalidAllocation] and changes nothing. A release of the same tag
///   on the same edge frees it for the allocation.
/// - `updateLoadAddress`, `updateStoreAddress`, `updateStoreData`,
///   `updateLoadExecution`, and `commitStore` are always taken. Each changes
///   an entry that is live after release and allocation, including one
///   allocated on the same edge. Bit zero of the load execution state is
///   executed and bit one waits for a miss.
/// - `releaseLoad` and `releaseStore` are always taken. Each clears an entry
///   that was live before the edge.
/// - `cancelLoads` and `cancelStores` are taken only while [canCancel] is
///   high. Each clears every entry selected by its mask and reports the
///   selected bits that name inactive entries.
///
/// An always-taken action whose target is out of range or not live raises
/// [invalidMutation] and changes nothing. The diagnostics and the
/// inactive-cancellation masks depend combinationally on the offered actions
/// and payloads. [canAllocate] and [canCancel] depend only on `quiesce`, so
/// they are mutually exclusive and independent of every action.
///
/// For one entry on one edge the precedence is release, allocation, late
/// update, then cancellation. When reusing an identity on the same edge, the
/// parent must not issue mutations for the old occupant. Allocation uses a
/// shared queue tag wide enough for either queue; updates and releases use the
/// tag width of the corresponding queue. Synchronous `reset` clears every
/// entry.
/// {@category Flow Control}
class ExternallyAllocatedLoadStoreState<MetadataType extends Logic>
    extends Module {
  /// Number of load entries.
  final int loadCount;

  /// Number of store entries.
  final int storeCount;

  /// High when an allocation is taken, which is while `quiesce` is low.
  Logic get canAllocate => output('canAllocate');

  /// High when a cancellation is taken, which is while `quiesce` is high.
  Logic get canCancel => output('canCancel');

  /// Current load entries by physical queue identity.
  late final List<LoadQueueEntry<MetadataType>> loadEntries;

  /// Current store entries by physical queue identity.
  late final List<StoreQueueEntry<MetadataType>> storeEntries;

  /// Occupied load identities.
  Logic get occupiedLoads => output('occupiedLoads');

  /// Occupied store identities.
  Logic get occupiedStores => output('occupiedStores');

  /// Taken allocation with an invalid or already occupied identity.
  Logic get invalidAllocation => output('invalidAllocation');

  /// Taken update, commit, or release with no live target.
  Logic get invalidMutation => output('invalidMutation');

  /// Taken cancellation bits selecting inactive load entries.
  Logic get cancelInactiveLoads => output('cancelInactiveLoads');

  /// Taken cancellation bits selecting inactive store entries.
  Logic get cancelInactiveStores => output('cancelInactiveStores');

  /// High when allocation is stopped and no transaction is retained.
  Logic get quiesced => output('quiesced');

  /// Creates externally allocated load/store state driven by explicit actions.
  ExternallyAllocatedLoadStoreState({
    required Logic clk,
    required Logic reset,
    required Logic quiesce,
    required Logic allocate,
    required AllocatedMemoryOperation<MetadataType> allocation,
    required Logic updateLoadAddress,
    required Tagged<MemoryAccess> loadAddressUpdate,
    required Logic updateStoreAddress,
    required Tagged<MemoryAccess> storeAddressUpdate,
    required Logic updateStoreData,
    required Tagged<Logic> storeDataUpdate,
    required Logic updateLoadExecution,
    required Tagged<Logic> loadExecutionUpdate,
    required Logic releaseLoad,
    required TagRelease loadRelease,
    required Logic commitStore,
    required TagRelease storeCommit,
    required Logic releaseStore,
    required TagRelease storeRelease,
    required Logic cancelLoads,
    required Logic loadCancellationMask,
    required Logic cancelStores,
    required Logic storeCancellationMask,
    required this.loadCount,
    required this.storeCount,
    super.name = 'externally_allocated_load_store_state',
  }) : super(
          definitionName: 'ExternallyAllocatedLoadStoreState_'
              'L${loadCount}_S${storeCount}_'
              'Q${allocation.sequenceWidth}_'
              '${payloadShapesIdentity([
                allocation,
                loadAddressUpdate,
                storeAddressUpdate,
                storeDataUpdate,
                loadExecutionUpdate
              ])}',
        ) {
    if (loadCount < 1 || storeCount < 1) {
      throw ArgumentError('Load and store counts must be positive.');
    }
    final request = allocation.request;
    final loadTagWidth = max(1, loadCount.log2Ceil);
    final storeTagWidth = max(1, storeCount.log2Ceil);
    final requiredQueueTagWidth = max(loadTagWidth, storeTagWidth);
    if (allocation.queueTagWidth < requiredQueueTagWidth ||
        loadAddressUpdate.tagWidth != loadTagWidth ||
        loadAddressUpdate.data.address.width != request.access.address.width ||
        loadAddressUpdate.data.byteEnable.width !=
            request.access.byteEnable.width ||
        storeAddressUpdate.tagWidth != storeTagWidth ||
        storeAddressUpdate.data.address.width != request.access.address.width ||
        storeAddressUpdate.data.byteEnable.width !=
            request.access.byteEnable.width ||
        storeDataUpdate.tagWidth != storeTagWidth ||
        storeDataUpdate.data.width != request.data.width ||
        loadExecutionUpdate.tagWidth != loadTagWidth ||
        loadExecutionUpdate.data.width != 2 ||
        loadRelease.tagWidth != loadTagWidth ||
        storeCommit.tagWidth != storeTagWidth ||
        storeRelease.tagWidth != storeTagWidth ||
        loadCancellationMask.width != loadCount ||
        storeCancellationMask.width != storeCount) {
      throw ArgumentError('Queue transaction shapes must match capacities.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localQuiesce = addInput('quiesce', quiesce);
    final localAllocate = addInput('allocate', allocate);
    final localAllocation = addTypedInput('allocation', allocation);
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
    final localUpdateLoadExecution =
        addInput('updateLoadExecution', updateLoadExecution);
    final localLoadExecutionUpdate =
        addTypedInput('loadExecutionUpdate', loadExecutionUpdate);
    final localReleaseLoad = addInput('releaseLoad', releaseLoad);
    final localLoadRelease = addTypedInput('loadRelease', loadRelease);
    final localCommitStore = addInput('commitStore', commitStore);
    final localStoreCommit = addTypedInput('storeCommit', storeCommit);
    final localReleaseStore = addInput('releaseStore', releaseStore);
    final localStoreRelease = addTypedInput('storeRelease', storeRelease);
    final localCancelLoads = addInput('cancelLoads', cancelLoads);
    final localLoadCancellationMask = addInput(
        'loadCancellationMask', loadCancellationMask,
        width: loadCount);
    final localCancelStores = addInput('cancelStores', cancelStores);
    final localStoreCancellationMask = addInput(
        'storeCancellationMask', storeCancellationMask,
        width: storeCount);
    final localRequest = localAllocation.request;

    final loadPrototype = LoadQueueEntry<MetadataType>(
      localRequest.metadata.cloneTyped(),
      addressWidth: localRequest.access.address.width,
      byteCount: localRequest.access.byteEnable.width,
      memorySequenceWidth: localAllocation.sequenceWidth,
      loadSequenceWidth: localAllocation.sequenceWidth,
      destinationTagWidth: localRequest.destinationTagWidth,
    );
    final storePrototype = StoreQueueEntry<MetadataType>(
      localRequest.metadata.cloneTyped(),
      dataWidth: localRequest.data.width,
      addressWidth: localRequest.access.address.width,
      byteCount: localRequest.access.byteEnable.width,
      memorySequenceWidth: localAllocation.sequenceWidth,
      storeSequenceWidth: localAllocation.sequenceWidth,
    );
    final storedLoads = [
      for (var slot = 0; slot < loadCount; slot++)
        loadPrototype.cloneTyped(name: '${name}_load_$slot'),
    ];
    final storedStores = [
      for (var slot = 0; slot < storeCount; slot++)
        storePrototype.cloneTyped(name: '${name}_store_$slot'),
    ];
    loadEntries = [
      for (var slot = 0; slot < loadCount; slot++)
        addTypedPayloadOutput(this, 'loadEntry$slot', loadPrototype),
    ];
    storeEntries = [
      for (var slot = 0; slot < storeCount; slot++)
        addTypedPayloadOutput(this, 'storeEntry$slot', storePrototype),
    ];
    for (var slot = 0; slot < loadCount; slot++) {
      loadEntries[slot] <= storedLoads[slot];
    }
    for (var slot = 0; slot < storeCount; slot++) {
      storeEntries[slot] <= storedStores[slot];
    }

    final loadLiveBits = [
      for (var slot = 0; slot < loadCount; slot++)
        Logic(name: '${name}_load_${slot}_live'),
    ];
    final storeLiveBits = [
      for (var slot = 0; slot < storeCount; slot++)
        Logic(name: '${name}_store_${slot}_live'),
    ];
    final liveLoads = loadLiveBits.rconcat().named('${name}_live_loads');
    final liveStores = storeLiveBits.rconcat().named('${name}_live_stores');
    addOutput('occupiedLoads', width: loadCount) <= liveLoads;
    addOutput('occupiedStores', width: storeCount) <= liveStores;
    addOutput('invalidAllocation');
    addOutput('invalidMutation');
    addOutput('cancelInactiveLoads', width: loadCount);
    addOutput('cancelInactiveStores', width: storeCount);
    addOutput('canAllocate') <= ~localQuiesce;
    addOutput('canCancel') <= localQuiesce;
    addOutput('quiesced') <= localQuiesce;

    final allocationAccepted =
        (localAllocate & canAllocate).named('${name}_allocation_accepted');
    final loadCancellationAccepted = (localCancelLoads & canCancel)
        .named('${name}_load_cancellation_accepted');
    final storeCancellationAccepted = (localCancelStores & canCancel)
        .named('${name}_store_cancellation_accepted');

    Logic inRange(Logic tag, int count) => count.bitLength > tag.width
        ? Const(1)
        : tag.lt(Const(count, width: tag.width));
    Logic selected(Logic mask, Logic tag) {
      var value = mask[mask.width - 1];
      for (var slot = mask.width - 2; slot >= 0; slot--) {
        value = mux(tag.eq(slot), mask[slot], value);
      }
      return value;
    }

    final allocationTag = localAllocation.queueTag;
    Logic matchesAllocationTag(Logic tag) =>
        allocationTag.eq(tag.zeroExtend(allocationTag.width));
    final validLoadRelease = localReleaseLoad &
        inRange(localLoadRelease.tag, loadCount) &
        selected(liveLoads, localLoadRelease.tag);
    final validStoreRelease = localReleaseStore &
        inRange(localStoreRelease.tag, storeCount) &
        selected(liveStores, localStoreRelease.tag);
    final allocatingStore = allocationAccepted & localRequest.isStore;
    final allocatingLoad = allocationAccepted & ~localRequest.isStore;
    final loadAllocationInRange = inRange(allocationTag, loadCount);
    final storeAllocationInRange = inRange(allocationTag, storeCount);
    final replacingReleasedLoad =
        validLoadRelease & matchesAllocationTag(localLoadRelease.tag);
    final replacingReleasedStore =
        validStoreRelease & matchesAllocationTag(localStoreRelease.tag);
    final loadTagOccupied =
        selected(liveLoads, allocationTag) & ~replacingReleasedLoad;
    final storeTagOccupied =
        selected(liveStores, allocationTag) & ~replacingReleasedStore;
    final validLoadAllocation =
        allocatingLoad & loadAllocationInRange & ~loadTagOccupied;
    final validStoreAllocation =
        allocatingStore & storeAllocationInRange & ~storeTagOccupied;
    invalidAllocation <=
        (allocatingLoad & (~loadAllocationInRange | loadTagOccupied)) |
            (allocatingStore & (~storeAllocationInRange | storeTagOccupied));

    Logic loadLiveAfterAllocation(Logic tag) =>
        (selected(liveLoads, tag) &
            ~(validLoadRelease & localLoadRelease.tag.eq(tag))) |
        (validLoadAllocation & matchesAllocationTag(tag));
    Logic storeLiveAfterAllocation(Logic tag) =>
        (selected(liveStores, tag) &
            ~(validStoreRelease & localStoreRelease.tag.eq(tag))) |
        (validStoreAllocation & matchesAllocationTag(tag));
    final validLoadAddressUpdate = localUpdateLoadAddress &
        inRange(localLoadAddressUpdate.tag, loadCount) &
        loadLiveAfterAllocation(localLoadAddressUpdate.tag);
    final validLoadExecutionUpdate = localUpdateLoadExecution &
        inRange(localLoadExecutionUpdate.tag, loadCount) &
        loadLiveAfterAllocation(localLoadExecutionUpdate.tag);
    final validStoreAddressUpdate = localUpdateStoreAddress &
        inRange(localStoreAddressUpdate.tag, storeCount) &
        storeLiveAfterAllocation(localStoreAddressUpdate.tag);
    final validStoreDataUpdate = localUpdateStoreData &
        inRange(localStoreDataUpdate.tag, storeCount) &
        storeLiveAfterAllocation(localStoreDataUpdate.tag);
    final validStoreCommit = localCommitStore &
        inRange(localStoreCommit.tag, storeCount) &
        storeLiveAfterAllocation(localStoreCommit.tag);
    invalidMutation <=
        (localUpdateLoadAddress & ~validLoadAddressUpdate) |
            (localUpdateLoadExecution & ~validLoadExecutionUpdate) |
            (localReleaseLoad & ~validLoadRelease) |
            (localUpdateStoreAddress & ~validStoreAddressUpdate) |
            (localUpdateStoreData & ~validStoreDataUpdate) |
            (localCommitStore & ~validStoreCommit) |
            (localReleaseStore & ~validStoreRelease);
    cancelInactiveLoads <=
        mux(loadCancellationAccepted, localLoadCancellationMask & ~liveLoads,
            Const(0, width: loadCount));
    cancelInactiveStores <=
        mux(storeCancellationAccepted, localStoreCancellationMask & ~liveStores,
            Const(0, width: storeCount));

    final proposedLoad =
        loadPrototype.cloneTyped(name: '${name}_proposed_load');
    proposedLoad.metadata <= localRequest.metadata;
    proposedLoad.address <= localRequest.access.address;
    proposedLoad.byteEnable <= localRequest.access.byteEnable;
    proposedLoad.memorySequence <= localAllocation.memorySequence;
    proposedLoad.loadSequence <= localAllocation.queueSequence;
    proposedLoad.destinationTag <= localRequest.destinationTag;
    proposedLoad.addressValid <= localRequest.addressValid;
    proposedLoad.executed <= Const(0);
    proposedLoad.waitingForMiss <= Const(0);
    final proposedStore =
        storePrototype.cloneTyped(name: '${name}_proposed_store');
    proposedStore.metadata <= localRequest.metadata;
    proposedStore.data <= localRequest.data;
    proposedStore.address <= localRequest.access.address;
    proposedStore.byteEnable <= localRequest.access.byteEnable;
    proposedStore.memorySequence <= localAllocation.memorySequence;
    proposedStore.storeSequence <= localAllocation.queueSequence;
    proposedStore.addressValid <= localRequest.addressValid;
    proposedStore.dataValid <= localRequest.dataValid;
    proposedStore.committed <= Const(0);
    proposedStore.draining <= Const(0);

    Sequential(localClk, reset: localReset, resetValues: {
      for (final live in loadLiveBits) live: 0,
      for (final live in storeLiveBits) live: 0,
      for (final load in storedLoads) load: 0,
      for (final store in storedStores) store: 0,
    }, [
      for (var load = 0; load < loadCount; load++) ...[
        If(validLoadRelease & localLoadRelease.tag.eq(load),
            then: [loadLiveBits[load] < 0, storedLoads[load] < 0]),
        If(validLoadAllocation & allocationTag.eq(load),
            then: [loadLiveBits[load] < 1, storedLoads[load] < proposedLoad]),
        If(validLoadAddressUpdate & localLoadAddressUpdate.tag.eq(load), then: [
          storedLoads[load].address < localLoadAddressUpdate.data.address,
          storedLoads[load].byteEnable < localLoadAddressUpdate.data.byteEnable,
          storedLoads[load].addressValid < 1,
        ]),
        If(validLoadExecutionUpdate & localLoadExecutionUpdate.tag.eq(load),
            then: [
              storedLoads[load].executed < localLoadExecutionUpdate.data[0],
              storedLoads[load].waitingForMiss <
                  localLoadExecutionUpdate.data[1],
            ]),
        If(loadCancellationAccepted & localLoadCancellationMask[load],
            then: [loadLiveBits[load] < 0, storedLoads[load] < 0]),
      ],
      for (var store = 0; store < storeCount; store++) ...[
        If(validStoreRelease & localStoreRelease.tag.eq(store),
            then: [storeLiveBits[store] < 0, storedStores[store] < 0]),
        If(validStoreAllocation & allocationTag.eq(store), then: [
          storeLiveBits[store] < 1,
          storedStores[store] < proposedStore,
        ]),
        If(validStoreAddressUpdate & localStoreAddressUpdate.tag.eq(store),
            then: [
              storedStores[store].address <
                  localStoreAddressUpdate.data.address,
              storedStores[store].byteEnable <
                  localStoreAddressUpdate.data.byteEnable,
              storedStores[store].addressValid < 1,
            ]),
        If(validStoreDataUpdate & localStoreDataUpdate.tag.eq(store), then: [
          storedStores[store].data < localStoreDataUpdate.data,
          storedStores[store].dataValid < 1,
        ]),
        If(validStoreCommit & localStoreCommit.tag.eq(store),
            then: [storedStores[store].committed < 1]),
        If(storeCancellationAccepted & localStoreCancellationMask[store],
            then: [storeLiveBits[store] < 0, storedStores[store] < 0]),
      ],
    ]);
  }
}
