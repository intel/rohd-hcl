// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_pool_lane_allocation_plan.dart
// Lane-aligned planning across independent allocation pools.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';

int _maximumOfferTagWidth(List<List<Logic>> offeredTags) =>
    offeredTags.expand((pool) => pool).map((tag) => tag.width).fold(0, max);

String _allocationPlanName(
        List<Logic> lanePools, List<List<Logic>> offeredTags) =>
    'MultiPoolLaneAllocationPlan_'
    'L${lanePools.length}_P${offeredTags.length}_'
    'O${offeredTags.map((pool) => pool.length).join('x')}_'
    'T${_maximumOfferTagWidth(offeredTags)}';

/// Plans lane-aligned allocation from multiple independent resource pools.
///
/// Demanding valid dense lanes select one pool each. Stable offer masks and
/// tags are compacted independently per pool, then mapped back into original
/// lane order. The plan is valid only when every pool has enough offers and
/// every demanding valid lane selects a configured pool.
///
/// This component is combinational and does not drive allocation ready signals.
/// A caller gates [selectedOfferMasks] with the common transaction acceptance
/// from `AtomicDispatchCoordinator`. Irrevocable pool offers and an irrevocable
/// dispatch bundle keep the proposed plan stable until that acceptance.
class MultiPoolLaneAllocationPlan extends Module {
  /// Number of dense payload lanes.
  final int laneCount;

  /// Number of independent allocation pools.
  final int poolCount;

  /// Width of zero-extended allocated tags.
  final int tagWidth;

  /// One allocated tag per original payload lane.
  late final List<Logic> laneTags;

  /// Selected allocation offers for each pool.
  late final List<Logic> selectedOfferMasks;

  /// Number of valid lanes demanding each pool.
  late final List<Logic> poolDemandCounts;

  /// Number of currently valid offers from each pool.
  late final List<Logic> poolOfferCounts;

  /// High when every demanding valid lane can receive its selected allocation.
  Logic get enoughOffers => output('enoughOffers');

  /// One bit per demanding valid lane selecting no configured pool.
  Logic get invalidLanePools => output('invalidLanePools');

  /// High when `validCount` exceeds [laneCount].
  Logic get invalidValidCount => output('invalidValidCount');

  /// Creates a multi-pool lane allocation plan.
  ///
  /// [laneDemandMask] optionally suppresses allocation for individual lanes.
  /// When omitted, every valid lane demands an allocation.
  MultiPoolLaneAllocationPlan({
    required Logic validCount,
    required List<Logic> lanePools,
    required List<List<Logic>> offeredTags,
    required List<Logic> offerValidMasks,
    Logic? laneDemandMask,
    super.name = 'multi_pool_lane_allocation_plan',
  })  : laneCount = lanePools.length,
        poolCount = offeredTags.length,
        tagWidth = _maximumOfferTagWidth(offeredTags),
        super(
          definitionName: _allocationPlanName(lanePools, offeredTags),
        ) {
    if (laneCount < 1 ||
        poolCount < 1 ||
        offeredTags.any((pool) => pool.isEmpty) ||
        offerValidMasks.length != poolCount ||
        tagWidth < 1) {
      throw ArgumentError('Lanes, pools, and pool offers must be non-empty.');
    }
    final poolIdWidth = max(1, poolCount.log2Ceil);
    if (lanePools.any((pool) => pool.width < poolIdWidth) ||
        validCount.width < max(1, (laneCount + 1).log2Ceil) ||
        (laneDemandMask != null && laneDemandMask.width != laneCount)) {
      throw ArgumentError('Lane pool and valid-count widths are insufficient.');
    }
    for (var pool = 0; pool < poolCount; pool++) {
      if (offerValidMasks[pool].width != offeredTags[pool].length ||
          offeredTags[pool]
              .any((tag) => tag.width != offeredTags[pool].first.width)) {
        throw ArgumentError(
            'Each pool needs one valid bit per consistently sized offer.');
      }
    }

    final localValidCount =
        addInput('validCount', validCount, width: validCount.width);
    final localLaneDemandMask = addInput(
      'laneDemandMask',
      laneDemandMask ?? Const(-1, width: laneCount),
      width: laneCount,
    );
    final localLanePools = [
      for (var lane = 0; lane < laneCount; lane++)
        addInput('lanePool$lane', lanePools[lane], width: lanePools[lane].width)
    ];
    final localOfferedTags = [
      for (var pool = 0; pool < poolCount; pool++)
        [
          for (var offer = 0; offer < offeredTags[pool].length; offer++)
            addInput('pool${pool}Tag$offer', offeredTags[pool][offer],
                width: offeredTags[pool][offer].width)
        ]
    ];
    final localOfferValidMasks = [
      for (var pool = 0; pool < poolCount; pool++)
        addInput('pool${pool}OfferValid', offerValidMasks[pool],
            width: offerValidMasks[pool].width)
    ];

    addOutput('enoughOffers');
    addOutput('invalidLanePools', width: laneCount);
    addOutput('invalidValidCount');
    laneTags = [
      for (var lane = 0; lane < laneCount; lane++)
        addOutput('laneTag$lane', width: tagWidth)
    ];
    selectedOfferMasks = [
      for (var pool = 0; pool < poolCount; pool++)
        addOutput('pool${pool}SelectedOffers', width: offeredTags[pool].length)
    ];
    final countWidth = max(
        max(1, (laneCount + 1).log2Ceil),
        max(1,
            (offeredTags.map((pool) => pool.length).reduce(max) + 1).log2Ceil));
    poolDemandCounts = [
      for (var pool = 0; pool < poolCount; pool++)
        addOutput('pool${pool}DemandCount', width: countWidth)
    ];
    poolOfferCounts = [
      for (var pool = 0; pool < poolCount; pool++)
        addOutput('pool${pool}OfferCount', width: countWidth)
    ];

    final validLanes = [
      for (var lane = 0; lane < laneCount; lane++)
        localValidCount.gt(Const(lane, width: localValidCount.width))
    ];
    final poolSpaceIsFull = poolCount == (1 << poolIdWidth);
    final invalidPools = [
      for (var lane = 0; lane < laneCount; lane++)
        validLanes[lane] &
            localLaneDemandMask[lane] &
            (poolSpaceIsFull
                ? Const(0)
                : ~localLanePools[lane]
                    .lt(Const(poolCount, width: localLanePools[lane].width)))
    ];
    final invalidPoolMask = invalidPools.rconcat();
    final countInvalid = localValidCount.gt(laneCount);
    invalidLanePools <= invalidPoolMask;
    invalidValidCount <= countInvalid;

    final demandPrefixes = <List<Logic>>[];
    final compactedPoolTags = <List<Logic>>[];
    final proposedSelections = <Logic>[];
    final poolsReady = <Logic>[];
    for (var pool = 0; pool < poolCount; pool++) {
      final prefixes = <Logic>[];
      Logic demand = Const(0, width: countWidth);
      for (var lane = 0; lane < laneCount; lane++) {
        prefixes.add(demand);
        final requestsPool = validLanes[lane] &
            localLaneDemandMask[lane] &
            localLanePools[lane].eq(pool);
        demand = demand + requestsPool.zeroExtend(countWidth);
      }
      demandPrefixes.add(prefixes);
      poolDemandCounts[pool] <= demand;

      final offerPrefixes = <Logic>[];
      Logic offerCount = Const(0, width: countWidth);
      for (var offer = 0; offer < localOfferedTags[pool].length; offer++) {
        offerPrefixes.add(offerCount);
        offerCount = offerCount +
            localOfferValidMasks[pool][offer].zeroExtend(countWidth);
      }
      poolOfferCounts[pool] <= offerCount;
      poolsReady.add(offerCount.gte(demand));
      final compacted = <Logic>[];
      for (var ordinal = 0;
          ordinal < localOfferedTags[pool].length;
          ordinal++) {
        Logic selected = Const(0, width: tagWidth);
        for (var offer = localOfferedTags[pool].length - 1;
            offer >= 0;
            offer--) {
          selected = mux(
              localOfferValidMasks[pool][offer] &
                  offerPrefixes[offer].eq(ordinal),
              localOfferedTags[pool][offer].zeroExtend(tagWidth),
              selected);
        }
        compacted.add(selected);
      }
      compactedPoolTags.add(compacted);
      proposedSelections.add([
        for (var offer = 0; offer < localOfferedTags[pool].length; offer++)
          localOfferValidMasks[pool][offer] & offerPrefixes[offer].lt(demand)
      ].rconcat());
    }

    final planValid =
        poolsReady.rconcat().and() & ~invalidPoolMask.or() & ~countInvalid;
    enoughOffers <= planValid;
    for (var pool = 0; pool < poolCount; pool++) {
      selectedOfferMasks[pool] <=
          mux(planValid, proposedSelections[pool],
              Const(0, width: proposedSelections[pool].width));
    }
    for (var lane = 0; lane < laneCount; lane++) {
      Logic selectedTag = Const(0, width: tagWidth);
      for (var pool = poolCount - 1; pool >= 0; pool--) {
        var poolTag = compactedPoolTags[pool].first;
        for (var ordinal = compactedPoolTags[pool].length - 1;
            ordinal >= 0;
            ordinal--) {
          poolTag = mux(demandPrefixes[pool][lane].eq(ordinal),
              compactedPoolTags[pool][ordinal], poolTag);
        }
        selectedTag = mux(localLanePools[lane].eq(pool), poolTag, selectedTag);
      }
      laneTags[lane] <=
          mux(planValid & validLanes[lane] & localLaneDemandMask[lane],
              selectedTag, Const(0, width: tagWidth));
    }
  }
}
