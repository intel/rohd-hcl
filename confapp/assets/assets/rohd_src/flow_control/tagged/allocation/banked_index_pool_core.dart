// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// banked_index_pool_core.dart
// Protocol-neutral banked multi-lane allocation and release of free indices.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/allocation/index_allocator.dart';
import 'package:rohd_hcl/src/flow_control/tagged/allocation/ready_valid_multi_index_pool.dart';
import 'package:rohd_hcl/src/memory/allocation/tag_release.dart';
import 'package:rohd_hcl/src/memory/storage/banked_memory_layout.dart';

String _bankedIndexPoolCoreDefinitionName(
        int capacity,
        int bankCount,
        int releaseLaneCount,
        List<int>? initiallyAvailableIndices,
        MemoryBankingPolicy bankingPolicy,
        String allocationPolicyName,
        String bankImplementationName) =>
    'BankedIndexPool_C${capacity}_B${bankCount}_'
    'R${releaseLaneCount}_I${initiallyAvailableIndices?.join('_') ?? 'all'}_'
    'M${bankingPolicy.name}_P${allocationPolicyName}_'
    'S$bankImplementationName';

/// Composes independent index-allocation banks into one global identity pool.
///
/// The parent drives one `allocate` bit per bank, one `release` bit with a
/// global index per release lane, and `restore` with a complete ownership
/// bitmap. Global indices are mapped onto banks and bank-local rows through
/// [layout].
///
/// Each bank owns one allocation lane, so a lane is a bank identity rather
/// than an age or a priority. Lane `n` offers `allocationIndices[n]`, an index
/// owned by bank `n`, while `allocationValid[n]` is high, and `allocate[n]`
/// takes that index only while the offer is valid. An offer is irrevocable:
/// one that is not taken on an edge is retained, with the same index, until
/// it is taken. A lane has no offer once its own bank is exhausted, whatever
/// the other banks hold. No offer depends on any `allocate` bit.
///
/// `release[m]` returns `releaseIndices[m]` and is taken only while
/// `canRelease[m]` is high. An index outside [capacity] can always be taken;
/// it is reported in [invalidReleases] and dropped. Otherwise `canRelease[m]`
/// is the readiness of lane `m` of the bank that owns the index, so it
/// depends combinationally on `releaseIndices[m]`. Every release lane has
/// its own lane on every bank: several releases may enter one bank on one
/// edge without arbitration. A bank applies them from lowest to highest
/// lane, so a later duplicate, like a release of an index that is not
/// allocated, is reported in [doubleReleases] and otherwise ignored.
///
/// `quiesce` is passed to every bank, and [quiesced] is high once every bank
/// is quiesced. `restore` is taken only while [canRestore] is high, which
/// requires every bank to be ready to restore; it then gives each bank its
/// own rows of `restoreMask` on one edge, so the banks never hold parts of
/// two different snapshots.
///
/// The banks are internal ready/valid allocators, and the rest of the timing
/// is theirs. The default bank is a flat `ReadyValidMultiIndexPool`, with
/// which `canRelease` is always high, an index released on an edge is a
/// candidate for a fresh offer of its bank in that same cycle and stays
/// allocated when it is taken on that edge, and [canRestore] requires
/// [quiesced] and no offered in-range `release`. No allocation or release
/// can then be taken on the same edge as a restore, except an out-of-range
/// release, which changes no state. A `bankImplementation` substitutes
/// another allocator, which may also lower `canRelease`.
///
/// Synchronous `reset` returns every bank to its share of the initially
/// available indices and abandons every retained offer.
/// `ReadyValidBankedIndexPool` attaches this core to ready/valid boundaries.
/// {@category Flow Control}
class BankedIndexPool extends Module {
  /// Number of independently managed indices.
  final int capacity;

  /// Width required to identify every managed index.
  final int indexWidth;

  /// Number of allocation lanes, which is the number of banks.
  final int allocationLaneCount;

  /// Number of ordered release lanes.
  final int releaseLaneCount;

  /// Flat index to bank and local-row geometry.
  final BankedMemoryLayout layout;

  /// Stable identity of each bank's allocation policy.
  final String allocationPolicyName;

  /// One independently allocatable ownership bank per allocation lane.
  late final List<RestorableMultiIndexAllocator> banks;

  /// One bit per allocation lane, high while that lane offers an index.
  late final List<Logic> allocationValid;

  /// The global index offered by each allocation lane, meaningful while that
  /// lane's [allocationValid] is high.
  late final List<Logic> allocationIndices;

  /// One bit per release lane, high when that lane's `release` would be
  /// taken.
  late final List<Logic> canRelease;

  /// High when `restore` would replace the ownership bitmap of every bank.
  Logic get canRestore => output('canRestore');

  /// Ownership after releases and each taken allocation-lane prefix.
  ///
  /// Entry zero contains ownership after taken releases. Entry `n + 1`
  /// additionally contains taken allocation lanes zero through `n`.
  late final List<Logic> allocatedMasksAfterAllocationPrefixes;

  /// Free-entry count reported independently by each bank.
  late final List<Logic> bankAvailableCounts;

  /// One exhausted indication per bank.
  Logic get bankExhausted => output('bankExhausted');

  /// One bit per currently allocated index.
  Logic get allocatedMask => output('allocatedMask');

  /// Number of currently allocated indices.
  Logic get allocatedCount => output('allocatedCount');

  /// Number of indices not yet taken from an allocation lane.
  Logic get availableCount => output('availableCount');

  /// High when every index is allocated.
  Logic get exhausted => output('exhausted');

  /// High when every bank is quiesced.
  Logic get quiesced => output('quiesced');

  /// One bit per allocation lane retaining a stalled offer.
  Logic get retainedAllocationLanes => output('retainedAllocationLanes');

  /// One bit per taken release outside the configured domain.
  Logic get invalidReleases => output('invalidReleases');

  /// One bit per release of an index already available.
  Logic get doubleReleases => output('doubleReleases');

  /// One bit per malformed fresh allocation-policy selection.
  Logic get invalidAllocationSelections =>
      output('invalidAllocationSelections');

  /// Creates a banked global index pool driven by explicit actions.
  ///
  /// [allocate] has one bit per bank. [release] has one bit per release lane,
  /// each with an [indexWidth]-bit entry of [releaseIndices]. [restoreMask]
  /// has one bit per index.
  ///
  /// Each bank is a flat `ReadyValidMultiIndexPool` using
  /// [allocationGenerator], unless [bankImplementation] supplies another
  /// allocator, which then owns its local allocation policy.
  BankedIndexPool(
      {required Logic clk,
      required Logic reset,
      required Logic quiesce,
      required List<Logic> allocate,
      required List<Logic> release,
      required List<Logic> releaseIndices,
      required Logic restore,
      required Logic restoreMask,
      required this.capacity,
      List<int>? initiallyAvailableIndices,
      MemoryBankingPolicy bankingPolicy = MemoryBankingPolicy.interleaved,
      IndexAllocationGenerator allocationGenerator =
          lowestFreeIndexAllocationGenerator,
      this.allocationPolicyName = 'lowestFree',
      RestorableMultiIndexAllocatorFunctor? bankImplementation,
      super.name = 'banked_index_pool'})
      : indexWidth = max(1, capacity.log2Ceil),
        allocationLaneCount = allocate.length,
        releaseLaneCount = release.length,
        layout = BankedMemoryLayout(
            entryCount: capacity,
            bankCount: allocate.length,
            policy: bankingPolicy),
        super(
            definitionName: _bankedIndexPoolCoreDefinitionName(
                capacity,
                allocate.length,
                release.length,
                initiallyAvailableIndices,
                bankingPolicy,
                allocationPolicyName,
                bankImplementation?.identity ?? 'flatBitmap')) {
    if (allocationLaneCount < 1 || releaseLaneCount < 1) {
      throw ArgumentError(
          'Allocation and release lane counts must be positive.');
    }
    if (releaseIndices.length != releaseLaneCount ||
        releaseIndices.any((index) => index.width != indexWidth) ||
        restoreMask.width != capacity) {
      throw ArgumentError(
          'Each release lane requires an index that represents every index, '
          'and the restore mask must contain one bit per index.');
    }
    if (bankImplementation != null &&
        (!identical(allocationGenerator, lowestFreeIndexAllocationGenerator) ||
            allocationPolicyName != 'lowestFree')) {
      throw ArgumentError(
          'A late-bound bank implementation owns its local allocation policy.');
    }
    final initialAvailability = initiallyAvailableIndices ??
        List<int>.generate(capacity, (index) => index);
    if (initialAvailability.toSet().length != initialAvailability.length ||
        initialAvailability.any((index) => index < 0 || index >= capacity)) {
      throw ArgumentError.value(
          initiallyAvailableIndices,
          'initiallyAvailableIndices',
          'Must contain unique indices in the configured capacity.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localQuiesce = addInput('quiesce', quiesce);
    final localAllocate = [
      for (var bank = 0; bank < allocationLaneCount; bank++)
        addInput('allocate$bank', allocate[bank]),
    ];
    final localRelease = [
      for (var lane = 0; lane < releaseLaneCount; lane++)
        addInput('release$lane', release[lane]),
    ];
    final localReleaseIndices = [
      for (var lane = 0; lane < releaseLaneCount; lane++)
        addInput('releaseIndex$lane', releaseIndices[lane], width: indexWidth),
    ];
    final localRestore = addInput('restore', restore);
    final localRestoreMask =
        addInput('restoreMask', restoreMask, width: capacity);

    allocationValid = [
      for (var bank = 0; bank < allocationLaneCount; bank++)
        addOutput('allocationValid$bank'),
    ];
    allocationIndices = [
      for (var bank = 0; bank < allocationLaneCount; bank++)
        addOutput('allocationIndex$bank', width: indexWidth),
    ];
    canRelease = [
      for (var lane = 0; lane < releaseLaneCount; lane++)
        addOutput('canRelease$lane'),
    ];
    addOutput('canRestore');

    // The bank allocators have a ready/valid contract, so each is driven
    // through internal interfaces that never reach this core's boundary.
    final bankAllocations = <ReadyAndValidInterface<Logic>>[];
    final bankReleases = <List<ReadyAndValidInterface<TagRelease>>>[];
    final bankRestores = <ReadyAndValidInterface<Logic>>[];
    banks = [];
    for (var bank = 0; bank < allocationLaneCount; bank++) {
      final depth = layout.bankEntryCount(bank);
      final localWidth = max(1, depth.log2Ceil);
      final allocation = ReadyAndValidInterface(
          Logic(name: '${name}_bank_${bank}_allocation', width: localWidth));
      final releasesForBank = [
        for (var lane = 0; lane < releaseLaneCount; lane++)
          ReadyAndValidInterface(TagRelease(
              tagWidth: localWidth, name: '${name}_bank_${bank}_release_$lane'))
      ];
      final bankRestore = ReadyAndValidInterface(
          Logic(name: '${name}_bank_${bank}_restore', width: depth));
      final availableRows = [
        for (final index in initialAvailability)
          if (layout.coordinateOf(index).bank == bank)
            layout.coordinateOf(index).row
      ];
      final child = bankImplementation == null
          ? ReadyValidMultiIndexPool(
              clk: localClk,
              reset: localReset,
              quiesce: localQuiesce,
              allocations: [allocation],
              releases: releasesForBank,
              restore: bankRestore,
              capacity: depth,
              initiallyAvailableIndices: availableRows,
              allocationGenerator: allocationGenerator,
              allocationPolicyName: allocationPolicyName,
              name: '${name}_bank_$bank')
          : bankImplementation(
              clk: localClk,
              reset: localReset,
              quiesce: localQuiesce,
              allocations: [allocation],
              releases: releasesForBank,
              restore: bankRestore,
              capacity: depth,
              initiallyAvailableIndices: availableRows,
              name: '${name}_bank_$bank');
      bankAllocations.add(allocation);
      bankReleases.add(releasesForBank);
      bankRestores.add(bankRestore);
      banks.add(child);
    }

    // A bank takes its offer only while it is valid, so the action needs no
    // further gating here.
    for (var bank = 0; bank < allocationLaneCount; bank++) {
      final localAllocation = bankAllocations[bank];
      Logic globalIndex = Const(0, width: indexWidth);
      for (var row = layout.bankEntryCount(bank) - 1; row >= 0; row--) {
        globalIndex = mux(
            localAllocation.data.eq(row),
            Const(layout.flatIndex(bank: bank, row: row), width: indexWidth),
            globalIndex);
      }
      allocationValid[bank] <= localAllocation.valid;
      allocationIndices[bank] <= globalIndex;
      localAllocation.ready <= localAllocate[bank];
    }

    final capacityFillsTagSpace = capacity == (1 << indexWidth);
    final releaseInRange = [
      for (var lane = 0; lane < releaseLaneCount; lane++)
        if (capacityFillsTagSpace)
          Const(1)
        else
          localReleaseIndices[lane]
              .lt(Const(capacity, width: indexWidth))
              .named('${name}_release_${lane}_in_range')
    ];
    for (var lane = 0; lane < releaseLaneCount; lane++) {
      var selectedReady = ~releaseInRange[lane];
      for (var bank = 0; bank < allocationLaneCount; bank++) {
        final bankRelease = bankReleases[bank][lane];
        Logic bankMatch = Const(0);
        Logic localRow = Const(0, width: bankRelease.data.tag.width);
        for (final index in layout.indicesInBank(bank)) {
          final coordinate = layout.coordinateOf(index);
          final matches = localReleaseIndices[lane].eq(index);
          bankMatch = bankMatch | matches;
          localRow = mux(
              matches, Const(coordinate.row, width: localRow.width), localRow);
        }
        bankRelease.valid <= localRelease[lane] & bankMatch;
        bankRelease.data.tag <= localRow;
        selectedReady = selectedReady | (bankMatch & bankRelease.ready);
      }
      canRelease[lane] <= selectedReady;
    }

    final allRestoreReady = bankRestores
        .map((bankRestore) => bankRestore.ready)
        .reduce((left, right) => left & right);
    canRestore <= allRestoreReady;
    for (var bank = 0; bank < allocationLaneCount; bank++) {
      bankRestores[bank].valid <= localRestore & allRestoreReady;
      bankRestores[bank].data <=
          [
            for (var row = layout.bankEntryCount(bank) - 1; row >= 0; row--)
              localRestoreMask[layout.flatIndex(bank: bank, row: row)]
          ].concat();
    }

    addOutput('allocatedMask', width: capacity);
    final countWidth = max(1, (capacity + 1).log2Ceil);
    addOutput('allocatedCount', width: countWidth);
    addOutput('availableCount', width: countWidth);
    addOutput('exhausted');
    addOutput('quiesced');
    addOutput('retainedAllocationLanes', width: allocationLaneCount);
    addOutput('invalidReleases', width: releaseLaneCount);
    addOutput('doubleReleases', width: releaseLaneCount);
    addOutput('invalidAllocationSelections', width: allocationLaneCount);
    addOutput('bankExhausted', width: allocationLaneCount);
    bankAvailableCounts = [
      for (var bank = 0; bank < allocationLaneCount; bank++)
        addOutput('bankAvailableCount$bank',
            width: banks[bank].availableCount.width)
    ];
    allocatedMasksAfterAllocationPrefixes = [
      for (var prefix = 0; prefix <= allocationLaneCount; prefix++)
        addOutput('allocatedMaskAfterAllocationPrefix$prefix', width: capacity)
    ];

    final currentAllocated = [
      for (var index = 0; index < capacity; index++)
        banks[layout.coordinateOf(index).bank]
            .allocatedMask[layout.coordinateOf(index).row]
    ].rconcat();
    allocatedMask <= currentAllocated;
    for (var prefix = 0; prefix <= allocationLaneCount; prefix++) {
      allocatedMasksAfterAllocationPrefixes[prefix] <=
          [
            for (var index = capacity - 1; index >= 0; index--)
              banks[layout.coordinateOf(index).bank]
                          .allocatedMasksAfterAllocationPrefixes[
                      layout.coordinateOf(index).bank < prefix ? 1 : 0]
                  [layout.coordinateOf(index).row]
          ].concat();
    }
    final allocatedSum = banks
        .map((bank) => bank.allocatedCount.zeroExtend(countWidth))
        .reduce((left, right) => left + right);
    final availableSum = banks
        .map((bank) => bank.availableCount.zeroExtend(countWidth))
        .reduce((left, right) => left + right);
    allocatedCount <= allocatedSum;
    availableCount <= availableSum;
    exhausted <= availableSum.eq(0);
    quiesced <=
        banks
            .map((bank) => bank.quiesced)
            .reduce((left, right) => left & right);
    retainedAllocationLanes <=
        [for (final bank in banks) bank.retainedAllocationLanes[0]].rconcat();
    invalidReleases <=
        [
          for (var lane = releaseLaneCount - 1; lane >= 0; lane--)
            (canRelease[lane] & localRelease[lane])
                    .named('${name}_release_${lane}_taken') &
                ~releaseInRange[lane]
        ].concat();
    doubleReleases <=
        [
          for (var lane = releaseLaneCount - 1; lane >= 0; lane--)
            banks
                .map((bank) => bank.doubleReleases[lane])
                .reduce((left, right) => left | right)
        ].concat();
    invalidAllocationSelections <=
        [for (final bank in banks) bank.invalidAllocationSelections[0]]
            .rconcat();
    bankExhausted <= [for (final bank in banks) bank.exhausted].rconcat();
    for (var bank = 0; bank < allocationLaneCount; bank++) {
      bankAvailableCounts[bank] <= banks[bank].availableCount;
    }
  }
}
