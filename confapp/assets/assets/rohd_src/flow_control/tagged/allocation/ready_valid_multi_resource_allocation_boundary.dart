// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_multi_resource_allocation_boundary.dart
// Atomic lane-to-resource allocation binding.
//
// 2026 September 6
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

String _multiResourceAllocationDefinitionName<LogicType extends Logic>(
    ReadyValidInterface<CompactedLanes<LogicType>> dispatch,
    List<Logic> lanePools,
    List<List<ReadyValidInterface<Logic>>> allocationOffers,
    ReadyValidInterface<CompactedLanes<AllocatedLane<LogicType>>> downstream,
    bool hasDemandMask) {
  final tagWidths = allocationOffers
      .expand((pool) => pool)
      .map((offer) => offer.data.width)
      .join('x');
  return 'ReadyValidMultiResourceAllocation_'
      'L${lanePools.length}_P${allocationOffers.length}_'
      'T${tagWidths}_W${dispatch.data.lanes.elementWidth}_'
      '${hasDemandMask ? 'Mask' : 'NoMask'}_'
      '${lanePools.map((pool) => pool.width).join('x')}_'
      '${allocationOffers.map((pool) => pool.length).join('x')}_'
      '${payloadShapesIdentity([dispatch.data, downstream.data])}';
}

/// Binds dense payload lanes to independent resource-pool offers atomically.
///
/// Each valid demanding lane selects one resource pool through `lanePools`.
/// Offers are compacted independently within each pool, and the selected
/// offers are accepted only when the complete downstream allocation bundle is
/// accepted. The boundary therefore cannot partially consume a mixed-resource
/// dispatch transaction.
///
/// The boundary owns only the ready/valid composition. Resource ownership,
/// allocation order, release, restore, and generation policy remain in the
/// independent pool implementations supplied through [allocationOffers].
/// The tags in [allocationPlan] are zero-extended to the widest offer tag, so
/// a backend can slice or translate them according to its selected resource
/// policy.
///
/// {@category Flow Control}
class ReadyValidMultiResourceAllocationBoundary<LogicType extends Logic>
    extends Module {
  /// Number of dense dispatch lanes.
  final int laneCount;

  /// Number of independent resource pools.
  final int poolCount;

  /// Width of zero-extended allocation tags.
  final int tagWidth;

  /// Local dispatch stream consumed by this boundary.
  late final IrrevocableReadyValidInterface<CompactedLanes<LogicType>> dispatch;

  /// Local resource-pool offer streams consumed by this boundary.
  late final List<List<IrrevocableReadyValidInterface<Logic>>> allocationOffers;

  /// Allocated dispatch stream produced by this boundary.
  late final IrrevocableReadyValidInterface<
      CompactedLanes<AllocatedLane<LogicType>>> downstream;

  /// Lane-to-resource and offer-selection plan.
  late final MultiPoolLaneAllocationPlan allocationPlan;

  /// High when the allocated dispatch bundle is accepted.
  Logic get allocationAccepted => output('allocationAccepted');

  /// One bit per lane indicating that the lane requests a resource.
  Logic get allocationRequired => output('allocationRequired');

  /// One bit per lane accepted as an allocation in the current transaction.
  Logic get acceptedAllocationLanes => output('acceptedAllocationLanes');

  /// High when the dispatch count is outside the non-empty lane range.
  Logic get invalidDispatchCount => output('invalidDispatchCount');

  /// High when the configured offers can satisfy every lane demand.
  Logic get enoughOffers => output('enoughOffers');

  /// One bit per demanding lane selecting an invalid resource pool.
  Logic get invalidLanePools => output('invalidLanePools');

  /// High when the input dispatch count exceeds [laneCount].
  Logic get invalidValidCount => output('invalidValidCount');

  /// Creates an atomic multi-resource allocation boundary.
  ReadyValidMultiResourceAllocationBoundary({
    required Logic quiesce,
    required IrrevocableReadyValidInterface<CompactedLanes<LogicType>> dispatch,
    required List<Logic> lanePools,
    required List<List<ReadyValidInterface<Logic>>> allocationOffers,
    required IrrevocableReadyValidInterface<
            CompactedLanes<AllocatedLane<LogicType>>>
        downstream,
    Logic? laneDemandMask,
    super.name = 'ready_valid_multi_resource_allocation',
  })  : laneCount = lanePools.length,
        poolCount = allocationOffers.length,
        tagWidth = _maximumOfferTagWidth(allocationOffers),
        super(
          definitionName: _multiResourceAllocationDefinitionName(dispatch,
              lanePools, allocationOffers, downstream, laneDemandMask != null),
        ) {
    if (laneCount < 1 ||
        poolCount < 1 ||
        allocationOffers.any((pool) => pool.isEmpty) ||
        tagWidth < 1) {
      throw ArgumentError(
          'Lanes, resource pools, and resource offers must be non-empty.');
    }
    final poolIdWidth = max(1, poolCount.log2Ceil);
    if (lanePools.any((pool) => pool.width < poolIdWidth) ||
        dispatch.data.laneCount != laneCount ||
        dispatch.data.countWidth < max(1, (laneCount + 1).log2Ceil) ||
        (laneDemandMask != null && laneDemandMask.width != laneCount)) {
      throw ArgumentError(
          'Lane, pool, demand, and dispatch shapes must match.');
    }
    if (allocationOffers
        .expand((pool) => pool)
        .any((offer) => offer.data.width < 1)) {
      throw ArgumentError('Resource offer tags must have positive width.');
    }
    if (downstream.data.laneCount != laneCount ||
        downstream.data.countWidth != dispatch.data.countWidth ||
        downstream.data.lanes.arrayElements.any((lane) =>
            lane.tagWidth != tagWidth ||
            lane.data.width != dispatch.data.lanes.elementWidth)) {
      throw ArgumentError(
          'Dispatch and allocated-dispatch lane shapes must match.');
    }
    for (var lane = 0; lane < laneCount; lane++) {
      if (!rohdPayloadsCompatible([
        dispatch.data.lanes.arrayElements[lane],
        downstream.data.lanes.arrayElements[lane].data
      ], ignoreConstantNames: true)) {
        throw ArgumentError('Corresponding lane payloads must be compatible.');
      }
    }

    dispatch.requireProviderComposableWith(ReadyValidContract.irrevocable,
        consumerName: name);
    downstream.requireConsumerComposableWith(ReadyValidContract.irrevocable,
        providerName: name);
    for (final pool in allocationOffers) {
      for (final offer in pool) {
        offer.requireProviderComposableWith(ReadyValidContract.irrevocable,
            consumerName: name);
      }
    }

    final localQuiesce = addInput('quiesce', quiesce);
    this.dispatch = addPairInterface(dispatch, PairRole.consumer,
        uniquify: (original) => 'dispatch_$original');
    this.downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');
    final localLanePools = [
      for (var lane = 0; lane < laneCount; lane++)
        addInput(
          'lanePool$lane',
          lanePools[lane],
          width: lanePools[lane].width,
        ),
    ];
    final localLaneDemandMask = laneDemandMask == null
        ? Const(-1, width: laneCount)
        : addInput('laneDemandMask', laneDemandMask, width: laneCount);
    this.allocationOffers = [
      for (var pool = 0; pool < poolCount; pool++)
        [
          for (var offer = 0; offer < allocationOffers[pool].length; offer++)
            addPairInterfaceFrom(
              IrrevocableReadyValidInterface<Logic>(
                cloneInterfacePayload(allocationOffers[pool][offer].data),
              ),
              allocationOffers[pool][offer],
              PairRole.consumer,
              uniquify: (original) => 'pool${pool}_offer${offer}_$original',
            ),
        ],
    ];

    allocationPlan = MultiPoolLaneAllocationPlan(
      validCount: this.dispatch.data.validCount,
      lanePools: localLanePools,
      offeredTags: [
        for (final pool in this.allocationOffers)
          [for (final offer in pool) offer.data],
      ],
      offerValidMasks: [
        for (final pool in this.allocationOffers)
          [for (final offer in pool) offer.valid].rconcat(),
      ],
      laneDemandMask: localLaneDemandMask,
      name: '${name}_plan',
    );

    final validLanes = [
      for (var lane = 0; lane < laneCount; lane++)
        this.dispatch.data.validCount.gt(
              Const(lane, width: this.dispatch.data.countWidth),
            ),
    ];
    final hasValidLanes = this.dispatch.data.validCount.neq(0);
    final invalidDispatchCount =
        ~hasValidLanes | allocationPlan.invalidValidCount;
    final planValid =
        allocationPlan.enoughOffers & ~invalidDispatchCount & ~localQuiesce;
    addOutput('allocationAccepted') <= this.downstream.accepted;
    addOutput('allocationRequired', width: laneCount) <=
        (localLaneDemandMask & validLanes.rconcat())
            .named('${name}_allocation_required');
    addOutput('acceptedAllocationLanes', width: laneCount) <=
        mux(
          this.downstream.accepted,
          localLaneDemandMask & validLanes.rconcat(),
          Const(0, width: laneCount),
        ).named('${name}_accepted_lanes');
    addOutput('invalidDispatchCount') <= invalidDispatchCount;
    addOutput('enoughOffers') <= allocationPlan.enoughOffers;
    addOutput('invalidLanePools', width: laneCount) <=
        allocationPlan.invalidLanePools;
    addOutput('invalidValidCount') <= allocationPlan.invalidValidCount;

    this.dispatch.ready <= this.downstream.ready & planValid;
    this.downstream.valid <= this.dispatch.valid & planValid;
    this.downstream.data.validCount <= this.dispatch.data.validCount;
    this.downstream.data.consumedMask <= this.dispatch.data.consumedMask;
    for (var lane = 0; lane < laneCount; lane++) {
      final source = this.dispatch.data.lanes.arrayElements[lane];
      final allocated = this.downstream.data.lanes.arrayElements[lane];
      allocated.data <= source;
      allocated.tag <= allocationPlan.laneTags[lane];
      allocated.allocated <= validLanes[lane] & localLaneDemandMask[lane];
    }

    for (var pool = 0; pool < poolCount; pool++) {
      for (var offer = 0; offer < this.allocationOffers[pool].length; offer++) {
        this.allocationOffers[pool][offer].ready <=
            this.downstream.accepted &
                allocationPlan.selectedOfferMasks[pool][offer];
      }
    }
  }
}

int _maximumOfferTagWidth(
        List<List<ReadyValidInterface<Logic>>> allocationOffers) =>
    allocationOffers
        .expand((pool) => pool)
        .map((offer) => offer.data.width)
        .fold(0, max);
