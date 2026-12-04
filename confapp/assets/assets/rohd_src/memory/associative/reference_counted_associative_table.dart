// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reference_counted_associative_table.dart
// Reference-counted associative allocation and reclamation table.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/memory/associative/associative_matcher.dart' as typed;
import 'package:rohd_hcl/rohd_hcl.dart';

/// A single-issue reference-counted associative table.
///
/// An `acquireEnable` request finds `acquireTag` or allocates a free index for
/// it. A hit increments that entry's count, while a miss allocates it with one
/// reference. `releaseEnable` decrements the count at `releaseIndex` and
/// invalidates the CAM entry and returns its index to the free pool when the
/// count reaches zero. Acquire and release are mutually exclusive per cycle.
///
/// `lookupTag` is independent and combinational: `lookupHit`, `lookupIndex`,
/// and `lookupReferenceCount` describe its current entry. This module
/// composes [typed.AssociativeMatcher], packed match selection, and
/// [ReadyValidIndexPool]; only tag and per-index reference-count state is
/// retained locally. Acquire and lookup tags must have compatible schemas
/// and are compared as packed bits.
/// {@category Memory}
class ReferenceCountedAssociativeTable extends Module {
  /// Number of associatively indexed entries.
  final int capacity;

  /// Largest count retained for one entry.
  final int maximumReferences;

  /// Width required to represent each index.
  final int indexWidth;

  /// Width required to represent each reference count.
  final int referenceCountWidth;

  /// High when `lookupTag` matches an allocated entry.
  Logic get lookupHit => output('lookupHit');

  /// Matching index for `lookupTag`, meaningful when `lookupHit` is high.
  Logic get lookupIndex => output('lookupIndex');

  /// Current count for `lookupTag`, zero on a miss.
  Logic get lookupReferenceCount => output('lookupReferenceCount');

  /// High when the current acquire request was accepted.
  Logic get acquireAccepted => output('acquireAccepted');

  /// Index acquired by the current accepted request.
  Logic get acquireIndex => output('acquireIndex');

  /// High when an accepted acquire reused an existing entry.
  Logic get acquireExisting => output('acquireExisting');

  /// High when the current release request was accepted.
  Logic get releaseAccepted => output('releaseAccepted');

  /// High when an accepted release removed its final reference.
  Logic get reclaimed => output('reclaimed');

  /// High when an acquire finds an entry already at [maximumReferences].
  Logic get referenceOverflow => output('referenceOverflow');

  /// High when a release names an invalid or unallocated index.
  Logic get invalidRelease => output('invalidRelease');

  /// High when acquire and release are requested together.
  Logic get operationConflict => output('operationConflict');

  /// Number of allocated entries.
  Logic get allocatedCount => output('allocatedCount');

  /// Allocation-valid sidecar bitmap, indexed by physical entry.
  Logic get allocatedTags => output('allocatedTags');

  /// High when no more distinct tags may be allocated.
  Logic get full => output('full');

  /// High when no tags are allocated.
  Logic get empty => output('empty');

  /// Creates a reference-counted associative table.
  ReferenceCountedAssociativeTable(
      {required Logic clk,
      required Logic reset,
      required Logic acquireEnable,
      required Logic acquireTag,
      required Logic releaseEnable,
      required Logic releaseIndex,
      required Logic lookupTag,
      required this.capacity,
      required this.maximumReferences,
      String name = 'reference_counted_associative_table'})
      : indexWidth = max(1, capacity.log2Ceil),
        referenceCountWidth = max(1, (maximumReferences + 1).log2Ceil),
        super(
            definitionName: 'ReferenceCountedAssociativeTable_C${capacity}_'
                'T${acquireTag.width}_R$maximumReferences',
            name: name) {
    if (capacity < 1 || maximumReferences < 1) {
      throw ArgumentError('Capacity and maximumReferences must be positive.');
    }
    if (!rohdPayloadsCompatible([acquireTag, lookupTag],
        allowRenamedClones: true)) {
      throw ArgumentError('Acquire and lookup tag payloads must match.');
    }
    if (releaseIndex.width != indexWidth) {
      throw ArgumentError.value(releaseIndex, 'releaseIndex',
          'Must have width $indexWidth for capacity $capacity.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localAcquireEnable = addInput('acquireEnable', acquireEnable);
    final localAcquireTag =
        addInput('acquireTag', acquireTag, width: acquireTag.width);
    final localReleaseEnable = addInput('releaseEnable', releaseEnable);
    final localReleaseIndex =
        addInput('releaseIndex', releaseIndex, width: indexWidth);
    final localLookupTag =
        addInput('lookupTag', lookupTag, width: lookupTag.width);
    final countWidth = max(1, (capacity + 1).log2Ceil);
    addOutput('lookupHit');
    addOutput('lookupIndex', width: indexWidth);
    addOutput('lookupReferenceCount', width: referenceCountWidth);
    addOutput('acquireAccepted');
    addOutput('acquireIndex', width: indexWidth);
    addOutput('acquireExisting');
    addOutput('releaseAccepted');
    addOutput('reclaimed');
    addOutput('referenceOverflow');
    addOutput('invalidRelease');
    addOutput('operationConflict');
    addOutput('allocatedCount', width: countWidth);
    addOutput('allocatedTags', width: capacity);
    addOutput('full');
    addOutput('empty');

    final storedTags = List.generate(
        capacity,
        (index) =>
            Logic(name: '${name}_stored_tag_$index', width: acquireTag.width));
    final entryValid = List.generate(
        capacity, (index) => Logic(name: '${name}_entry_valid_$index'));
    final validMask =
        entryValid.rconcat().named('${name}_associative_valid_mask');
    final lookupMatcher = typed.AssociativeMatcher<Logic>(
        query: localLookupTag,
        storedKeys: storedTags,
        validMask: validMask,
        name: '${name}_lookup_matcher');
    // The compatibility selector supplies implicit index values.
    // ignore: deprecated_member_use_from_same_package
    final lookupSelector = AssociativeMatchSelector(
        matchVector: lookupMatcher.matchVector,
        name: '${name}_lookup_selector');
    final acquireMatcher = typed.AssociativeMatcher<Logic>(
        query: localAcquireTag,
        storedKeys: storedTags,
        validMask: validMask,
        name: '${name}_acquire_matcher');
    // Implicit index values are also used for acquisition.
    // ignore: deprecated_member_use_from_same_package
    final acquireSelector = AssociativeMatchSelector(
        matchVector: acquireMatcher.matchVector,
        name: '${name}_acquire_selector');

    final allocation =
        IrrevocableReadyValidInterface<Logic>(Logic(width: indexWidth));
    final release =
        ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: indexWidth));
    final indexPool = ReadyValidIndexPool(
        clk: localClk,
        reset: localReset,
        allocation: allocation,
        release: release,
        capacity: capacity,
        name: '${name}_index_pool');
    final referenceCounts = List.generate(
        capacity,
        (index) => Logic(
            name: '${name}_reference_count_$index',
            width: referenceCountWidth));
    final capacityFillsIndexSpace = capacity == (1 << indexWidth);
    final releaseInRange = capacityFillsIndexSpace
        ? Const(1)
        : localReleaseIndex.lt(Const(capacity, width: indexWidth));

    Logic acquireReferenceCount = Const(0, width: referenceCountWidth);
    Logic lookupCount = Const(0, width: referenceCountWidth);
    Logic releaseReferenceCount = Const(0, width: referenceCountWidth);
    for (var index = capacity - 1; index >= 0; index--) {
      acquireReferenceCount = mux(acquireSelector.selectedIndex.eq(index),
          referenceCounts[index], acquireReferenceCount);
      lookupCount = mux(lookupSelector.selectedIndex.eq(index),
          referenceCounts[index], lookupCount);
      releaseReferenceCount = mux(localReleaseIndex.eq(index),
          referenceCounts[index], releaseReferenceCount);
    }
    lookupHit <= lookupMatcher.hit;
    lookupIndex <= lookupSelector.selectedIndex;
    lookupReferenceCount <=
        mux(lookupMatcher.hit, lookupCount,
            Const(0, width: referenceCountWidth));

    operationConflict <= localAcquireEnable & localReleaseEnable;
    final acquireHitAtLimit =
        acquireMatcher.hit & acquireReferenceCount.eq(maximumReferences);
    referenceOverflow <=
        localAcquireEnable & ~localReleaseEnable & acquireHitAtLimit;
    final acquireExistingRequest = localAcquireEnable &
        ~localReleaseEnable &
        acquireMatcher.hit &
        ~acquireHitAtLimit;
    allocation.ready <=
        localAcquireEnable & ~localReleaseEnable & ~acquireMatcher.hit;
    final acquireNew = allocation.accepted;
    acquireAccepted <= acquireExistingRequest | acquireNew;
    acquireExisting <= acquireExistingRequest;
    acquireIndex <=
        mux(acquireMatcher.hit, acquireSelector.selectedIndex, allocation.data);

    final validRelease = localReleaseEnable &
        ~localAcquireEnable &
        releaseInRange &
        releaseReferenceCount.neq(0);
    releaseAccepted <= validRelease;
    invalidRelease <=
        localReleaseEnable &
            ~localAcquireEnable &
            (~releaseInRange | releaseReferenceCount.eq(0));
    reclaimed <= validRelease & releaseReferenceCount.eq(1);
    release.valid <= reclaimed;
    release.data.tag <= localReleaseIndex;

    allocatedCount <= indexPool.allocatedCount;
    allocatedTags <= validMask;
    full <= indexPool.exhausted;
    empty <= indexPool.allocatedCount.eq(0);
    Sequential(localClk, reset: localReset, resetValues: {
      for (final referenceCount in referenceCounts) referenceCount: 0,
      for (final valid in entryValid) valid: 0,
      for (final tag in storedTags) tag: 0,
    }, [
      for (var index = 0; index < capacity; index++) ...[
        If(acquireExistingRequest & acquireSelector.selectedIndex.eq(index),
            then: [
              referenceCounts[index] < referenceCounts[index] + 1,
            ]),
        If(acquireNew & allocation.data.eq(index), then: [
          referenceCounts[index] < 1,
          storedTags[index] < localAcquireTag,
          entryValid[index] < 1,
        ]),
        If(validRelease & localReleaseIndex.eq(index), then: [
          referenceCounts[index] < referenceCounts[index] - 1,
        ]),
        If(reclaimed & localReleaseIndex.eq(index), then: [
          entryValid[index] < 0,
        ]),
      ],
    ]);
  }
}
