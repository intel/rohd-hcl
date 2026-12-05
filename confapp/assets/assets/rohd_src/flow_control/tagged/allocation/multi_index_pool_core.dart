// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_index_pool_core.dart
// Protocol-neutral multi-lane allocation and release of free indices.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/tagged/allocation/index_allocator.dart';
import 'package:rohd_hcl/src/memory/storage/register_file.dart';
import 'package:rohd_hcl/src/memory/storage/register_file_bank.dart';

/// Allocation-policy interpretation for a flat index pool.
enum IndexAllocationSelectionMode {
  /// Filter grants against unreserved candidates and require a legal grant.
  normalized,

  /// Preserve the single-lane `ReadyValidIndexPool` callback contract.
  ///
  /// Retained offers remain in the callback's free-candidate bitmap. Fresh
  /// validity follows free capacity, and the lowest raw grant is selected
  /// without filtering; an empty grant selects index zero.
  scalarCompatibility,
}

String _multiIndexPoolCoreDefinitionName(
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
  return 'MultiIndexPool_C${capacity}_A${allocationLaneCount}_'
      'R${releaseLaneCount}_I${initiallyAvailableIndices?.join('_') ?? 'all'}_'
      'P${allocationPolicyName}_D${demandGated ? 'Y' : 'N'}_'
      'M${masked ? 'Y' : 'N'}_W${withdrawable ? 'Y' : 'N'}$compatibility'
      '${storageIdentity == null ? '' : '_Storage_$storageIdentity'}';
}

/// Offers unique free indices on independent lanes and reclaims released ones.
///
/// The parent drives one `allocate` bit per allocation lane, one `release`
/// bit with an index per release lane, and `restore` with a complete
/// ownership bitmap.
///
/// Allocation lane `n` offers `allocationIndices[n]` while
/// `allocationValid[n]` is high, and `allocate[n]` takes that index only
/// while the offer is valid. An offer is irrevocable: one that is not taken
/// on an edge is retained, with the same index, until it is taken or
/// withdrawn, whatever `quiesce`, the lane's request, or its mask do
/// meanwhile. A retained offer reserves its index, so other lanes go on
/// offering different indices. Fresh offers are chosen in lane order, each
/// lane removing its choice from the candidates of later lanes. No offer
/// depends combinationally on any `allocate` bit; every fresh offer depends
/// on `release`, `releaseIndices`, `quiesce`, and the optional sidebands.
///
/// A `release` is always taken. Release lanes are applied from lowest to
/// highest lane, so a later duplicate release is reported in
/// [doubleReleases] and otherwise ignored, as is a release of an index that
/// is not allocated. An out-of-range release is reported in
/// [invalidReleases]. An index released on an edge is a candidate for a fresh
/// offer in that same cycle; when it is released and taken on one edge it
/// stays allocated.
///
/// `quiesce` stops fresh offers while retained offers and releases continue.
/// [quiesced] is high once no retained offer remains. `restore` is taken only
/// while [canRestore] is high, which requires [quiesced] and no offered
/// `release`, and so depends combinationally on both; it replaces the whole
/// ownership bitmap with `restoreMask`. No allocation or release can be
/// taken on the same edge as a restore.
///
/// The optional `allocationRequests` demand-gate fresh offers by lane, and
/// `allocationMasks` restrict each lane to a subset of the indices. An
/// `allocationWithdraws` bit hides its lane's retained offer in that cycle
/// and abandons it on the edge without allocating its index. It does not
/// affect a fresh offer, which is taken or retained as usual.
///
/// Synchronous `reset` restores the initial ownership and abandons every
/// retained offer. `ReadyValidMultiIndexPool` attaches this core to
/// ready/valid boundaries.
/// {@category Flow Control}
class MultiIndexPool extends Module {
  /// Number of independently managed indices.
  final int capacity;

  /// Width required to identify every managed index.
  final int indexWidth;

  /// Number of independent allocation lanes.
  final int allocationLaneCount;

  /// Number of ordered release lanes.
  final int releaseLaneCount;

  /// Stable identity of the configured allocation policy.
  final String allocationPolicyName;

  /// How callback grants and retained candidates are interpreted.
  final IndexAllocationSelectionMode selectionMode;

  /// One bit per allocation lane, high while that lane offers an index.
  late final List<Logic> allocationValid;

  /// The index offered by each allocation lane, meaningful while that lane's
  /// [allocationValid] is high.
  late final List<Logic> allocationIndices;

  /// High when `restore` would replace the ownership bitmap.
  Logic get canRestore => output('canRestore');

  /// Ownership after releases and each taken allocation-lane prefix.
  ///
  /// Entry zero contains ownership after taken releases. Entry `n + 1`
  /// additionally contains taken allocation lanes zero through `n`. Every
  /// entry is `restoreMask` on an edge that takes a restore.
  late final List<Logic> allocatedMasksAfterAllocationPrefixes;

  /// One bit per currently allocated index.
  Logic get allocatedMask => output('allocatedMask');

  /// Number of currently allocated indices.
  Logic get allocatedCount => output('allocatedCount');

  /// Number of indices not yet taken from an allocation lane.
  Logic get availableCount => output('availableCount');

  /// High when every index is allocated.
  Logic get exhausted => output('exhausted');

  /// High when fresh offers are blocked and no retained offer remains.
  Logic get quiesced => output('quiesced');

  /// One bit per allocation lane retaining a stalled offer.
  Logic get retainedAllocationLanes => output('retainedAllocationLanes');

  /// One bit per release outside the configured domain.
  Logic get invalidReleases => output('invalidReleases');

  /// One bit per release of an index already available.
  Logic get doubleReleases => output('doubleReleases');

  /// One bit per malformed fresh allocation-policy selection.
  Logic get invalidAllocationSelections =>
      output('invalidAllocationSelections');

  /// Creates a multi-lane index pool driven by explicit actions.
  ///
  /// [allocate] has one bit per allocation lane. [release] has one bit per
  /// release lane, each with an [indexWidth]-bit entry of [releaseIndices].
  /// [restoreMask] has one bit per index.
  ///
  /// [allocationGenerator] is instantiated independently for each lane over a
  /// candidate bitmap with earlier offers removed. Its combinational grant
  /// must not depend on the supplied `accepted` signal; that signal is only for
  /// advancing policy state on a clock edge.
  ///
  /// [storageImplementation] optionally backs ownership with a register file.
  /// Retained offers remain flops. The default is synthesizable flops; a
  /// model functor selects a simulation-only implementation.
  MultiIndexPool(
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
      List<Logic>? allocationRequests,
      List<Logic>? allocationMasks,
      List<Logic>? allocationWithdraws,
      IndexAllocationGenerator allocationGenerator =
          lowestFreeIndexAllocationGenerator,
      this.allocationPolicyName = 'lowestFree',
      this.selectionMode = IndexAllocationSelectionMode.normalized,
      RegisterFileFunctor? storageImplementation,
      super.name = 'multi_index_pool'})
      : indexWidth = max(1, capacity.log2Ceil),
        allocationLaneCount = allocate.length,
        releaseLaneCount = release.length,
        super(
            definitionName: _multiIndexPoolCoreDefinitionName(
                capacity,
                allocate.length,
                release.length,
                initiallyAvailableIndices,
                allocationPolicyName,
                allocationRequests != null,
                allocationMasks != null,
                allocationWithdraws != null,
                selectionMode,
                storageImplementation?.identity)) {
    if (capacity < 1 || allocationLaneCount < 1 || releaseLaneCount < 1) {
      throw ArgumentError(
          'Capacity and allocation and release lane counts must be positive.');
    }
    if (selectionMode == IndexAllocationSelectionMode.scalarCompatibility &&
        (allocationLaneCount != 1 ||
            releaseLaneCount != 1 ||
            allocationRequests != null ||
            allocationMasks != null ||
            allocationWithdraws != null)) {
      throw ArgumentError(
          'Scalar selection compatibility requires one allocation and release '
          'lane without request, mask, or withdrawal sidebands.');
    }
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(allocationPolicyName)) {
      throw ArgumentError.value(allocationPolicyName, 'allocationPolicyName',
          'Must be a valid SystemVerilog identifier fragment.');
    }
    if (!identical(allocationGenerator, lowestFreeIndexAllocationGenerator) &&
        allocationPolicyName == 'lowestFree') {
      throw ArgumentError.value(allocationPolicyName, 'allocationPolicyName',
          'A custom allocation generator requires a distinct policy name.');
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
    if (releaseIndices.length != releaseLaneCount ||
        releaseIndices.any((index) => index.width != indexWidth) ||
        restoreMask.width != capacity) {
      throw ArgumentError(
          'Each release lane requires an index that represents every index, '
          'and the restore mask must contain one bit per index.');
    }
    if (allocationRequests != null &&
        (allocationRequests.length != allocationLaneCount ||
            allocationRequests.any((request) => request.width != 1))) {
      throw ArgumentError(
          'allocationRequests must contain one bit per allocation lane.');
    }
    if (allocationMasks != null &&
        (allocationMasks.length != allocationLaneCount ||
            allocationMasks.any((mask) => mask.width != capacity))) {
      throw ArgumentError(
          'allocationMasks must contain one capacity-wide mask per lane.');
    }
    if (allocationWithdraws != null &&
        (allocationWithdraws.length != allocationLaneCount ||
            allocationWithdraws.any((withdraw) => withdraw.width != 1))) {
      throw ArgumentError(
          'allocationWithdraws must contain one bit per allocation lane.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localQuiesce = addInput('quiesce', quiesce);
    final localRequests = allocationRequests == null
        ? null
        : [
            for (var lane = 0; lane < allocationLaneCount; lane++)
              addInput('allocationRequest$lane', allocationRequests[lane]),
          ];
    final localMasks = allocationMasks == null
        ? null
        : [
            for (var lane = 0; lane < allocationLaneCount; lane++)
              addInput('allocationMask$lane', allocationMasks[lane],
                  width: capacity),
          ];
    final localWithdraws = allocationWithdraws == null
        ? null
        : [
            for (var lane = 0; lane < allocationLaneCount; lane++)
              addInput('allocationWithdraw$lane', allocationWithdraws[lane]),
          ];
    final localAllocate = [
      for (var lane = 0; lane < allocationLaneCount; lane++)
        addInput('allocate$lane', allocate[lane]),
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
      for (var lane = 0; lane < allocationLaneCount; lane++)
        addOutput('allocationValid$lane'),
    ];
    allocationIndices = [
      for (var lane = 0; lane < allocationLaneCount; lane++)
        addOutput('allocationIndex$lane', width: indexWidth),
    ];
    addOutput('canRestore');
    final countWidth = max(1, (capacity + 1).log2Ceil);
    addOutput('allocatedMask', width: capacity);
    addOutput('allocatedCount', width: countWidth);
    addOutput('availableCount', width: countWidth);
    addOutput('exhausted');
    addOutput('quiesced');
    addOutput('retainedAllocationLanes', width: allocationLaneCount);
    addOutput('invalidReleases', width: releaseLaneCount);
    addOutput('doubleReleases', width: releaseLaneCount);
    addOutput('invalidAllocationSelections', width: allocationLaneCount);
    allocatedMasksAfterAllocationPrefixes = [
      for (var prefix = 0; prefix <= allocationLaneCount; prefix++)
        addOutput('allocatedMaskAfterAllocationPrefix$prefix', width: capacity)
    ];

    final allocationTaken = [
      for (var lane = 0; lane < allocationLaneCount; lane++)
        (localAllocate[lane] & allocationValid[lane])
            .named('${name}_allocation_${lane}_taken'),
    ];
    final allocated = List.generate(
        capacity, (index) => Logic(name: '${name}_allocated_$index'));
    final offerRetained = List.generate(allocationLaneCount,
        (lane) => Logic(name: '${name}_offer_${lane}_retained'));
    final retainedIndex = List.generate(
        allocationLaneCount,
        (lane) =>
            Logic(name: '${name}_retained_index_$lane', width: indexWidth));
    final retainedActive = [
      for (var lane = 0; lane < allocationLaneCount; lane++)
        (offerRetained[lane] & ~(localWithdraws?[lane] ?? Const(0)))
            .named('${name}_offer_${lane}_active'),
    ];

    final capacityFillsIndexSpace = capacity == (1 << indexWidth);
    var ownershipAfterReleases = List<Logic>.of(allocated);
    final invalidReleaseLanes = <Logic>[];
    final doubleReleaseLanes = <Logic>[];
    for (var lane = 0; lane < releaseLaneCount; lane++) {
      final offered = localRelease[lane];
      final releaseIndex = localReleaseIndices[lane];
      final inRange = capacityFillsIndexSpace
          ? Const(1)
          : releaseIndex
              .lt(Const(capacity, width: indexWidth))
              .named('${name}_release_${lane}_in_range');
      Logic wasAllocated = Const(0);
      for (var index = capacity - 1; index >= 0; index--) {
        wasAllocated = mux(releaseIndex.eq(index),
            ownershipAfterReleases[index], wasAllocated);
      }
      final valid = (offered & inRange & wasAllocated)
          .named('${name}_release_${lane}_valid');
      invalidReleaseLanes.add(offered & ~inRange);
      doubleReleaseLanes.add(offered & inRange & ~wasAllocated);
      ownershipAfterReleases = [
        for (var index = 0; index < capacity; index++)
          (ownershipAfterReleases[index] & ~(valid & releaseIndex.eq(index)))
              .named('${name}_owned_${index}_after_release_$lane')
      ];
    }

    var candidates = [
      for (var index = 0; index < capacity; index++)
        (~ownershipAfterReleases[index])
            .named('${name}_candidate_after_releases_$index')
    ];
    for (var lane = 0;
        selectionMode == IndexAllocationSelectionMode.normalized &&
            lane < allocationLaneCount;
        lane++) {
      candidates = [
        for (var index = 0; index < capacity; index++)
          (candidates[index] &
                  ~(retainedActive[lane] & retainedIndex[lane].eq(index)))
              .named('${name}_candidate_${index}_without_retained_$lane')
      ];
    }

    final invalidSelections = <Logic>[];
    for (var lane = 0; lane < allocationLaneCount; lane++) {
      final laneRequested = localRequests?[lane] ?? Const(1);
      final eligibleCandidates = [
        for (var index = 0; index < capacity; index++)
          (candidates[index] & (localMasks?[lane][index] ?? Const(1)))
              .named('${name}_lane_${lane}_eligible_$index'),
      ];
      final generated = allocationGenerator(
          available: eligibleCandidates,
          accepted: allocationTaken[lane],
          clk: localClk,
          reset: localReset,
          name: '${name}_allocation_${lane}_grant');
      if (generated.length != capacity ||
          generated.any((grant) => grant.width != 1)) {
        throw ArgumentError.value(allocationGenerator, 'allocationGenerator',
            'Must return one one-bit grant per managed index.');
      }

      Logic found = Const(0);
      Logic selected = Const(0, width: indexWidth);
      Logic multiple = Const(0);
      Logic unavailable = Const(0);
      for (var index = 0; index < capacity; index++) {
        final validGrant =
            selectionMode == IndexAllocationSelectionMode.scalarCompatibility
                ? generated[index]
                : generated[index] & eligibleCandidates[index];
        final choose = validGrant & ~found;
        selected = mux(choose, Const(index, width: indexWidth), selected)
            .named('${name}_allocation_${lane}_selected_through_$index');
        multiple = (multiple | (found & validGrant))
            .named('${name}_allocation_${lane}_multiple_through_$index');
        unavailable =
            (unavailable | (generated[index] & ~eligibleCandidates[index]))
                .named('${name}_allocation_${lane}_unavailable_through_$index');
        found = (found | validGrant)
            .named('${name}_allocation_${lane}_found_through_$index');
      }
      final candidatesExist = eligibleCandidates
          .rconcat()
          .or()
          .named('${name}_lane_${lane}_has_candidate');
      final selectionAvailable =
          selectionMode == IndexAllocationSelectionMode.scalarCompatibility
              ? candidatesExist
              : found;
      final freshValid = (~localQuiesce &
              ~offerRetained[lane] &
              laneRequested &
              selectionAvailable)
          .named('${name}_allocation_${lane}_fresh_valid');
      allocationValid[lane] <= retainedActive[lane] | freshValid;
      allocationIndices[lane] <=
          mux(offerRetained[lane], retainedIndex[lane], selected);
      invalidSelections.add(~offerRetained[lane] &
          laneRequested &
          (multiple | unavailable | (candidatesExist & ~found)));
      candidates = [
        for (var index = 0; index < capacity; index++)
          (candidates[index] & ~(freshValid & selected.eq(index)))
              .named('${name}_candidate_${index}_after_offer_$lane')
      ];
    }

    final takenAllocations = [
      for (var index = 0; index < capacity; index++)
        [
          for (var lane = 0; lane < allocationLaneCount; lane++)
            allocationTaken[lane] & allocationIndices[lane].eq(index)
        ]
            .fold<Logic>(Const(0), (taken, lane) => taken | lane)
            .named('${name}_index_${index}_accepted')
    ];
    final retainedMask = retainedActive.rconcat();
    final isQuiesced =
        (localQuiesce & ~retainedMask.or()).named('${name}_quiesced');
    final releaseOffered = localRelease
        .reduce((left, right) => left | right)
        .named('${name}_release_offered');
    canRestore <= isQuiesced & ~releaseOffered;
    final restoreTaken =
        (localRestore & canRestore).named('${name}_restore_taken');
    var ownershipPrefix = ownershipAfterReleases;
    allocatedMasksAfterAllocationPrefixes[0] <=
        mux(restoreTaken, localRestoreMask, ownershipPrefix.rconcat());
    for (var lane = 0; lane < allocationLaneCount; lane++) {
      ownershipPrefix = [
        for (var index = 0; index < capacity; index++)
          (ownershipPrefix[index] |
                  (allocationTaken[lane] & allocationIndices[lane].eq(index)))
              .named('${name}_owned_${index}_after_allocation_$lane')
      ];
      allocatedMasksAfterAllocationPrefixes[lane + 1] <=
          mux(restoreTaken, localRestoreMask, ownershipPrefix.rconcat());
    }
    final allocatedSum = allocated
        .map((entry) => entry.zeroExtend(countWidth))
        .reduce((left, right) => left + right)
        .named('${name}_allocated_sum');
    allocatedMask <= allocated.rconcat();
    allocatedCount <= allocatedSum;
    availableCount <= Const(capacity, width: countWidth) - allocatedCount;
    exhausted <= allocatedCount.eq(capacity);
    quiesced <= isQuiesced;
    retainedAllocationLanes <= retainedMask;
    invalidReleases <= invalidReleaseLanes.rconcat();
    doubleReleases <= doubleReleaseLanes.rconcat();
    invalidAllocationSelections <= invalidSelections.rconcat();

    Sequential(localClk, reset: localReset, resetValues: {
      if (storageImplementation == null)
        for (var index = 0; index < capacity; index++)
          allocated[index]: initialAvailability.contains(index) ? 0 : 1,
      for (final retained in offerRetained) retained: 0,
      for (final index in retainedIndex) index: 0
    }, [
      for (var lane = 0; lane < allocationLaneCount; lane++) ...[
        If(
            offerRetained[lane] &
                ((localWithdraws?[lane] ?? Const(0)) | allocationTaken[lane]),
            then: [
              offerRetained[lane] < 0,
            ],
            orElse: [
              If(
                  ~offerRetained[lane] &
                      allocationValid[lane] &
                      ~localAllocate[lane],
                  then: [
                    offerRetained[lane] < 1,
                    retainedIndex[lane] < allocationIndices[lane],
                  ]),
            ])
      ],
      if (storageImplementation == null)
        for (var index = 0; index < capacity; index++)
          If(restoreTaken, then: [
            allocated[index] < localRestoreMask[index],
          ], orElse: [
            allocated[index] <
                ownershipAfterReleases[index] | takenAllocations[index],
          ])
    ]);
    if (storageImplementation != null) {
      final current = Logic(name: '${name}_stored_ownership', width: capacity);
      for (var index = 0; index < capacity; index++) {
        allocated[index] <= current[index];
      }
      final next = Logic(name: '${name}_next_ownership', width: capacity);
      Combinational([
        If(restoreTaken, then: [
          next < localRestoreMask,
        ], orElse: [
          next <
              [
                for (var index = 0; index < capacity; index++)
                  ownershipAfterReleases[index] | takenAllocations[index]
              ].rconcat(),
        ])
      ]);
      connectRegisterFileBank(
        clk: localClk,
        reset: localReset,
        current: [current],
        next: [next],
        resetValues: [
          [
            for (var index = 0; index < capacity; index++)
              if (initialAvailability.contains(index))
                LogicValue.zero
              else
                LogicValue.one
          ].rconcat()
        ],
        implementation: storageImplementation,
        name: '${name}_ownership_storage',
      );
    }
  }
}
