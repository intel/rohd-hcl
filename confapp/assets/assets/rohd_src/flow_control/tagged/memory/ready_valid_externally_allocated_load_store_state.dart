// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_externally_allocated_load_store_state.dart
// Implementation of Ready Valid Externally Allocated Load Store State.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/memory/externally_allocated_load_store_state_core.dart';
import 'package:rohd_hcl/src/flow_control/tagged/memory/tagged_memory.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Ready/valid shell for [ExternallyAllocatedLoadStoreState].
///
/// Allocation policy is intentionally external. Accepted
/// [AllocatedMemoryOperation] transactions populate their supplied queue tag,
/// while late address, store-data, load-execution, commit, release, and
/// cancellation transactions update direct-index state.
///
/// Same-cycle precedence is release, allocation, late update, then
/// cancellation. Late updates target the live entry after release and
/// allocation. An update of an entry released without replacement is
/// reported and has no effect; the parent must not update an old occupant
/// when reusing its tag on that edge. Recovery cancellation clears every
/// selected final state.
/// {@category Flow Control}
class ReadyValidExternallyAllocatedLoadStoreState<MetadataType extends Logic>
    extends Module {
  /// Number of load entries.
  final int loadCount;

  /// Number of store entries.
  final int storeCount;

  /// Externally allocated memory operation.
  late final ReadyValidInterface<AllocatedMemoryOperation<MetadataType>>
      allocation;

  /// Tagged load-address update.
  late final ReadyValidInterface<Tagged<MemoryAccess>> loadAddressUpdate;

  /// Tagged store-address update.
  late final ReadyValidInterface<Tagged<MemoryAccess>> storeAddressUpdate;

  /// Tagged store-data update.
  late final ReadyValidInterface<Tagged<Logic>> storeDataUpdate;

  /// Tagged load execution state: bit zero is executed, bit one waits for miss.
  late final ReadyValidInterface<Tagged<Logic>> loadExecutionUpdate;

  /// Releases a completed load entry.
  late final ReadyValidInterface<TagRelease> loadRelease;

  /// Marks a store architecturally committed.
  late final ReadyValidInterface<TagRelease> storeCommit;

  /// Releases a drained store entry.
  late final ReadyValidInterface<TagRelease> storeRelease;

  /// Recovery cancellation mask for load entries.
  late final ReadyValidInterface<Logic> loadCancellationMask;

  /// Recovery cancellation mask for store entries.
  late final ReadyValidInterface<Logic> storeCancellationMask;

  /// Current load entries by physical queue identity.
  late final List<LoadQueueEntry<MetadataType>> loadEntries;

  /// Current store entries by physical queue identity.
  late final List<StoreQueueEntry<MetadataType>> storeEntries;

  /// Occupied load identities.
  Logic get occupiedLoads => output('occupiedLoads');

  /// Occupied store identities.
  Logic get occupiedStores => output('occupiedStores');

  /// Accepted allocation with an invalid or already occupied identity.
  Logic get invalidAllocation => output('invalidAllocation');

  /// Accepted update, commit, or release with no live target.
  Logic get invalidMutation => output('invalidMutation');

  /// Cancellation bits selecting inactive load entries.
  Logic get cancelInactiveLoads => output('cancelInactiveLoads');

  /// Cancellation bits selecting inactive store entries.
  Logic get cancelInactiveStores => output('cancelInactiveStores');

  /// High when allocation is stopped and no transaction is retained.
  Logic get quiesced => output('quiesced');

  /// Creates externally allocated load/store state.
  ReadyValidExternallyAllocatedLoadStoreState({
    required Logic clk,
    required Logic reset,
    required Logic quiesce,
    required ReadyValidInterface<AllocatedMemoryOperation<MetadataType>>
        allocation,
    required ReadyValidInterface<Tagged<MemoryAccess>> loadAddressUpdate,
    required ReadyValidInterface<Tagged<MemoryAccess>> storeAddressUpdate,
    required ReadyValidInterface<Tagged<Logic>> storeDataUpdate,
    required ReadyValidInterface<Tagged<Logic>> loadExecutionUpdate,
    required ReadyValidInterface<TagRelease> loadRelease,
    required ReadyValidInterface<TagRelease> storeCommit,
    required ReadyValidInterface<TagRelease> storeRelease,
    required ReadyValidInterface<Logic> loadCancellationMask,
    required ReadyValidInterface<Logic> storeCancellationMask,
    required this.loadCount,
    required this.storeCount,
    super.name = 'ready_valid_externally_allocated_load_store_state',
  }) : super(
          definitionName: 'ReadyValidExternallyAllocatedLoadStoreState_'
              'L${loadCount}_S${storeCount}_'
              'Q${allocation.data.sequenceWidth}_'
              '${payloadShapesIdentity([
                allocation.data,
                loadAddressUpdate.data,
                storeAddressUpdate.data,
                storeDataUpdate.data,
                loadExecutionUpdate.data
              ])}',
        ) {
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localQuiesce = addInput('quiesce', quiesce);
    this.allocation = addPairInterface(allocation, PairRole.consumer,
        uniquify: (original) => 'allocation_$original');
    this.loadAddressUpdate = addPairInterface(
        loadAddressUpdate, PairRole.consumer,
        uniquify: (original) => 'load_address_$original');
    this.storeAddressUpdate = addPairInterface(
        storeAddressUpdate, PairRole.consumer,
        uniquify: (original) => 'store_address_$original');
    this.storeDataUpdate = addPairInterface(storeDataUpdate, PairRole.consumer,
        uniquify: (original) => 'store_data_$original');
    this.loadExecutionUpdate = addPairInterface(
        loadExecutionUpdate, PairRole.consumer,
        uniquify: (original) => 'load_execution_$original');
    this.loadRelease = addPairInterface(loadRelease, PairRole.consumer,
        uniquify: (original) => 'load_release_$original');
    this.storeCommit = addPairInterface(storeCommit, PairRole.consumer,
        uniquify: (original) => 'store_commit_$original');
    this.storeRelease = addPairInterface(storeRelease, PairRole.consumer,
        uniquify: (original) => 'store_release_$original');
    this.loadCancellationMask = addPairInterface(
        loadCancellationMask, PairRole.consumer,
        uniquify: (original) => 'load_cancel_$original');
    this.storeCancellationMask = addPairInterface(
        storeCancellationMask, PairRole.consumer,
        uniquify: (original) => 'store_cancel_$original');

    final allocate = Logic(name: '${name}_allocate');
    final allocationData = cloneTypedPayload(this.allocation.data);
    final updateLoadAddress = Logic(name: '${name}_update_load_address');
    final loadAddressData = cloneTypedPayload(this.loadAddressUpdate.data);
    final updateStoreAddress = Logic(name: '${name}_update_store_address');
    final storeAddressData = cloneTypedPayload(this.storeAddressUpdate.data);
    final updateStoreData = Logic(name: '${name}_update_store_data');
    final storeData = cloneTypedPayload(this.storeDataUpdate.data);
    final updateLoadExecution = Logic(name: '${name}_update_load_execution');
    final loadExecutionData = cloneTypedPayload(this.loadExecutionUpdate.data);
    final releaseLoad = Logic(name: '${name}_release_load');
    final loadReleaseData = cloneTypedPayload(this.loadRelease.data);
    final commitStore = Logic(name: '${name}_commit_store');
    final storeCommitData = cloneTypedPayload(this.storeCommit.data);
    final releaseStore = Logic(name: '${name}_release_store');
    final storeReleaseData = cloneTypedPayload(this.storeRelease.data);
    final cancelLoads = Logic(name: '${name}_cancel_loads');
    final loadCancellationData =
        cloneInterfacePayload(this.loadCancellationMask.data);
    final cancelStores = Logic(name: '${name}_cancel_stores');
    final storeCancellationData =
        cloneInterfacePayload(this.storeCancellationMask.data);
    final core = ExternallyAllocatedLoadStoreState<MetadataType>(
      clk: localClk,
      reset: localReset,
      quiesce: localQuiesce,
      allocate: allocate,
      allocation: allocationData,
      updateLoadAddress: updateLoadAddress,
      loadAddressUpdate: loadAddressData,
      updateStoreAddress: updateStoreAddress,
      storeAddressUpdate: storeAddressData,
      updateStoreData: updateStoreData,
      storeDataUpdate: storeData,
      updateLoadExecution: updateLoadExecution,
      loadExecutionUpdate: loadExecutionData,
      releaseLoad: releaseLoad,
      loadRelease: loadReleaseData,
      commitStore: commitStore,
      storeCommit: storeCommitData,
      releaseStore: releaseStore,
      storeRelease: storeReleaseData,
      cancelLoads: cancelLoads,
      loadCancellationMask: loadCancellationData,
      cancelStores: cancelStores,
      storeCancellationMask: storeCancellationData,
      loadCount: loadCount,
      storeCount: storeCount,
      name: '${name}_core',
    );

    // The core always takes an action that has no condition, so that
    // boundary is always ready.
    void attach<LogicType extends Logic>(
      ReadyValidInterface<LogicType> upstream,
      Logic accept,
      LogicType payload, {
      Logic? canAccept,
      bool supportsSameCycleReplacement = false,
    }) =>
        ReadyValidIngressAttachmentPolicy<LogicType>(
          supportsSameCycleReplacement: supportsSameCycleReplacement,
          coreGatesAccept: true,
        ).attach(
          upstream: upstream,
          canAccept: canAccept ?? Const(1),
          accept: accept,
          payload: payload,
        );
    attach(this.allocation, allocate, allocationData,
        canAccept: core.canAllocate, supportsSameCycleReplacement: true);
    attach(this.loadAddressUpdate, updateLoadAddress, loadAddressData);
    attach(this.storeAddressUpdate, updateStoreAddress, storeAddressData);
    attach(this.storeDataUpdate, updateStoreData, storeData);
    attach(this.loadExecutionUpdate, updateLoadExecution, loadExecutionData);
    attach(this.loadRelease, releaseLoad, loadReleaseData);
    attach(this.storeCommit, commitStore, storeCommitData);
    attach(this.storeRelease, releaseStore, storeReleaseData);
    attach(this.loadCancellationMask, cancelLoads, loadCancellationData,
        canAccept: core.canCancel);
    attach(this.storeCancellationMask, cancelStores, storeCancellationData,
        canAccept: core.canCancel);

    loadEntries = [
      for (var slot = 0; slot < loadCount; slot++)
        addTypedPayloadOutput(this, 'loadEntry$slot', core.loadEntries[slot])
          ..gets(core.loadEntries[slot]),
    ];
    storeEntries = [
      for (var slot = 0; slot < storeCount; slot++)
        addTypedPayloadOutput(this, 'storeEntry$slot', core.storeEntries[slot])
          ..gets(core.storeEntries[slot]),
    ];
    addOutput('occupiedLoads', width: loadCount) <= core.occupiedLoads;
    addOutput('occupiedStores', width: storeCount) <= core.occupiedStores;
    addOutput('invalidAllocation') <= core.invalidAllocation;
    addOutput('invalidMutation') <= core.invalidMutation;
    addOutput('cancelInactiveLoads', width: loadCount) <=
        core.cancelInactiveLoads;
    addOutput('cancelInactiveStores', width: storeCount) <=
        core.cancelInactiveStores;
    addOutput('quiesced') <= core.quiesced;
  }
}
