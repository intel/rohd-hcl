// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// load_store_queue_policy.dart
// Implementation of Load Store Queue Policy.
//
// 2026 September 6
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Selects load forwarding, memory issue, replay, and store drain.
///
/// State ownership and output retention remain external. Loads wait for every
/// older store address, forward only from the youngest fully covering older
/// store with available data, and remain blocked on partial overlap. The oldest
/// otherwise eligible load is selected. Stores drain only when the oldest live
/// store is committed and has complete address and data.
/// {@category Flow Control}
class LoadStoreQueuePolicy<MetadataType extends Logic> extends Module {
  /// Number of load entries.
  final int loadCount;

  /// Number of store entries.
  final int storeCount;

  /// One address matcher per load entry.
  late final List<MemoryAddressMatcher> addressMatchers;

  /// One forwarding selector per load entry.
  late final List<StoreForwardSelector> forwardSelectors;

  /// Loads blocked by unresolved older stores.
  Logic get unresolvedOlderStoreLoads => output('unresolvedOlderStoreLoads');

  /// Loads blocked by partial overlap with the youngest matching store.
  Logic get partialOverlapLoads => output('partialOverlapLoads');

  /// Loads waiting for data from a fully covering store.
  Logic get forwardingDataWaitLoads => output('forwardingDataWaitLoads');

  /// High when [selectedLoad] contains an eligible load.
  Logic get selectedLoadValid => output('selectedLoadValid');

  /// Selected load queue identity.
  Logic get selectedLoadTag => output('selectedLoadTag');

  /// Selected load issue decision.
  late final ConservativeLoadIssue<MetadataType> selectedLoad;

  /// High when [selectedStore] contains the oldest drainable store.
  Logic get selectedStoreValid => output('selectedStoreValid');

  /// Selected store queue identity.
  Logic get selectedStoreTag => output('selectedStoreTag');

  /// Selected oldest store.
  late final StoreQueueEntry<MetadataType> selectedStore;

  /// Creates combinational load/store issue policy.
  ///
  /// Optional [storeCandidateMasks] further restrict the stores considered by
  /// each load, with one [storeCount]-bit mask per load. Occupancy and wrapping
  /// age still qualify every candidate. Allocation-time older-store snapshots
  /// can therefore exclude reused slots without changing the selection policy.
  LoadStoreQueuePolicy({
    required Logic occupiedLoads,
    required Logic occupiedStores,
    required List<LoadQueueEntry<MetadataType>> loadEntries,
    required List<StoreQueueEntry<MetadataType>> storeEntries,
    required int maximumLiveEntries,
    List<Logic>? storeCandidateMasks,
    super.name = 'load_store_queue_policy',
  })  : loadCount = loadEntries.length,
        storeCount = storeEntries.length,
        super(
          definitionName: 'LoadStoreQueuePolicy_'
              'L${loadEntries.length}_S${storeEntries.length}_'
              'M$maximumLiveEntries'
              '${storeCandidateMasks == null ? '' : '_Masked'}_'
              '${payloadShapesIdentity([...loadEntries, ...storeEntries])}',
        ) {
    if (loadCount < 1 ||
        storeCount < 1 ||
        occupiedLoads.width != loadCount ||
        occupiedStores.width != storeCount) {
      throw ArgumentError('LSQ state and occupancy must be non-empty.');
    }
    if (storeCandidateMasks != null &&
        (storeCandidateMasks.length != loadCount ||
            storeCandidateMasks.any((mask) => mask.width != storeCount))) {
      throw ArgumentError(
        'Each load requires a store-candidate mask matching the store count.',
      );
    }
    final loadPrototype = loadEntries.first;
    final storePrototype = storeEntries.first;
    bool sameGeometry(LogicStructure first, LogicStructure second) =>
        first.elements.length == second.elements.length &&
        Iterable<int>.generate(first.elements.length - 1).every((index) =>
            first.elements[index + 1].width ==
            second.elements[index + 1].width);
    if (loadEntries.any((entry) =>
            !sameGeometry(entry, loadPrototype) ||
            entry.memorySequenceWidth != loadPrototype.memorySequenceWidth) ||
        storeEntries.any((entry) =>
            !sameGeometry(entry, storePrototype) ||
            entry.memorySequenceWidth != storePrototype.memorySequenceWidth) ||
        !rohdPayloadsCompatible(loadEntries.map((entry) => entry.metadata),
            ignoreConstantNames: true) ||
        !rohdPayloadsCompatible(storeEntries.map((entry) => entry.metadata),
            ignoreConstantNames: true) ||
        loadPrototype.memorySequenceWidth !=
            storePrototype.memorySequenceWidth ||
        loadPrototype.address.width != storePrototype.address.width ||
        loadPrototype.byteEnable.width != storePrototype.byteEnable.width ||
        maximumLiveEntries < loadCount + storeCount ||
        maximumLiveEntries >= (1 << (loadPrototype.memorySequenceWidth - 1))) {
      throw ArgumentError(
        'Load/store entries and wrapping sequence geometry must match.',
      );
    }

    final localOccupiedLoads =
        addInput('occupiedLoads', occupiedLoads, width: loadCount);
    final localOccupiedStores =
        addInput('occupiedStores', occupiedStores, width: storeCount);
    final localLoads = [
      for (var load = 0; load < loadCount; load++)
        addTypedInput('loadEntry$load', loadEntries[load]),
    ];
    final localStores = [
      for (var store = 0; store < storeCount; store++)
        addTypedInput('storeEntry$store', storeEntries[store]),
    ];
    final localCandidateMasks = storeCandidateMasks == null
        ? null
        : [
            for (var load = 0; load < loadCount; load++)
              addInput('storeCandidateMask$load', storeCandidateMasks[load],
                  width: storeCount),
          ];
    addOutput('unresolvedOlderStoreLoads', width: loadCount);
    addOutput('partialOverlapLoads', width: loadCount);
    addOutput('forwardingDataWaitLoads', width: loadCount);
    addOutput('selectedLoadValid');
    addOutput('selectedLoadTag', width: max(1, loadCount.log2Ceil));
    final selectedLoadPrototype = ConservativeLoadIssue<MetadataType>(
      loadPrototype.cloneTyped(name: '${name}_selected_load_entry'),
      dataWidth: storePrototype.data.width,
      name: '${name}_selected_load',
    );
    selectedLoad =
        addTypedPayloadOutput(this, 'selectedLoad', selectedLoadPrototype);
    addOutput('selectedStoreValid');
    addOutput('selectedStoreTag', width: max(1, storeCount.log2Ceil));
    selectedStore =
        addTypedPayloadOutput(this, 'selectedStore', storePrototype);

    final unresolvedBits = <Logic>[];
    final partialBits = <Logic>[];
    final dataWaitBits = <Logic>[];
    final loadEligibleBits = <Logic>[];
    final forwardedData = <Logic>[];
    addressMatchers = [];
    forwardSelectors = [];
    for (var load = 0; load < loadCount; load++) {
      final olderBits = [
        for (var store = 0; store < storeCount; store++)
          localOccupiedStores[store] &
              (localCandidateMasks?[load][store] ?? Const(1)) &
              isOlderWrappingAge(
                candidateAge: localStores[store].memorySequence,
                selectedAge: localLoads[load].memorySequence,
                name: '${name}_store_${store}_older_than_load_$load',
              ),
      ];
      final older =
          olderBits.rconcat().named('${name}_load_${load}_older_stores');
      final resolvedOlder = [
        for (var store = storeCount - 1; store >= 0; store--)
          localOccupiedStores[store] & localStores[store].addressValid,
      ].concat();
      final matcher = MemoryAddressMatcher(
        queryAddress: localLoads[load].address,
        queryByteEnable: localLoads[load].byteEnable,
        candidateValid: older & resolvedOlder,
        candidateAddresses: [
          for (final store in localStores) store.address,
        ],
        candidateByteEnables: [
          for (final store in localStores) store.byteEnable,
        ],
        name: '${name}_load_${load}_address_matcher',
      );
      final selector = StoreForwardSelector(
        olderStores: older,
        addressMatches: matcher.addressMatches,
        byteOverlaps: matcher.byteOverlaps,
        fullCoverage: matcher.fullCoverage,
        storeSequences: [
          for (final store in localStores) store.memorySequence,
        ],
        maximumLiveEntries: maximumLiveEntries,
        name: '${name}_load_${load}_forward_selector',
      );
      addressMatchers.add(matcher);
      forwardSelectors.add(selector);

      final unresolved = (older & ~resolvedOlder).or();
      var selectedData = localStores.last.data;
      var selectedDataValid = localStores.last.dataValid;
      for (var store = storeCount - 2; store >= 0; store--) {
        selectedData = mux(
          selector.selectedIndex.eq(store),
          localStores[store].data,
          selectedData,
        );
        selectedDataValid = mux(
          selector.selectedIndex.eq(store),
          localStores[store].dataValid,
          selectedDataValid,
        );
      }
      final pending = localOccupiedLoads[load] &
          localLoads[load].addressValid &
          ~localLoads[load].executed &
          ~localLoads[load].waitingForMiss;
      final canForward = selector.forwardValid & selectedDataValid;
      unresolvedBits.add(pending & unresolved);
      partialBits.add(pending & ~unresolved & selector.replayRequired);
      dataWaitBits.add(
        pending & ~unresolved & selector.forwardValid & ~selectedDataValid,
      );
      loadEligibleBits.add(
        pending & ~unresolved & (selector.memoryRequired | canForward),
      );
      forwardedData.add(selectedData);
    }
    unresolvedOlderStoreLoads <= unresolvedBits.rconcat();
    partialOverlapLoads <= partialBits.rconcat();
    forwardingDataWaitLoads <= dataWaitBits.rconcat();

    final loadSelection = WrappingAgeSelector(
      eligible: loadEligibleBits.rconcat(),
      ages: [for (final load in localLoads) load.memorySequence],
      maximumLiveEntries: maximumLiveEntries,
      name: '${name}_oldest_eligible_load',
    );
    // Select bits before reconstructing the output for packed metadata bridges.
    var selectedLoadEntry = localLoads.last.packed;
    var selectedForwardData = forwardedData.last;
    var selectedForwarded = forwardSelectors.last.forwardValid;
    for (var load = loadCount - 2; load >= 0; load--) {
      selectedLoadEntry = mux<Logic>(
        loadSelection.selectedIndex.eq(load),
        localLoads[load].packed,
        selectedLoadEntry,
        name: '${name}_selected_load_entry_$load',
      );
      selectedForwardData = mux(
        loadSelection.selectedIndex.eq(load),
        forwardedData[load],
        selectedForwardData,
      );
      selectedForwarded = mux(
        loadSelection.selectedIndex.eq(load),
        forwardSelectors[load].forwardValid,
        selectedForwarded,
      );
    }
    selectedLoadValid <= loadSelection.valid;
    selectedLoadTag <= loadSelection.selectedIndex;
    selectedLoad.entry <= selectedLoadEntry;
    selectedLoad.data <= selectedForwardData;
    selectedLoad.forwarded <= selectedForwarded;

    final storeSelection = WrappingAgeSelector(
      eligible: localOccupiedStores,
      ages: [for (final store in localStores) store.memorySequence],
      maximumLiveEntries: maximumLiveEntries,
      name: '${name}_oldest_store',
    );
    var selectedStoreEntry = localStores.last.packed;
    var selectedStoreReady = localStores.last.committed &
        localStores.last.addressValid &
        localStores.last.dataValid;
    for (var store = storeCount - 2; store >= 0; store--) {
      selectedStoreEntry = mux<Logic>(
        storeSelection.selectedIndex.eq(store),
        localStores[store].packed,
        selectedStoreEntry,
        name: '${name}_selected_store_entry_$store',
      );
      selectedStoreReady = mux(
        storeSelection.selectedIndex.eq(store),
        localStores[store].committed &
            localStores[store].addressValid &
            localStores[store].dataValid,
        selectedStoreReady,
      );
    }
    selectedStoreValid <= storeSelection.valid & selectedStoreReady;
    selectedStoreTag <= storeSelection.selectedIndex;
    selectedStore <= selectedStoreEntry;
  }
}
