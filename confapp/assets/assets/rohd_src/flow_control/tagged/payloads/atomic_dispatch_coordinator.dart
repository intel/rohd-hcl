// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// atomic_dispatch_coordinator.dart
// All-or-nothing dense dispatch acceptance across resource pools.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

String _atomicDispatchDefinitionName<LogicType extends Logic>(
        CompactedLanes<LogicType> dispatch, int resourceCount) =>
    'AtomicDispatchCoordinator_L${dispatch.laneCount}_'
    'R${resourceCount}_W${dispatch.lanes.elementWidth}';

/// Coordinates all-or-nothing acceptance of a dense dispatch bundle.
///
/// Each resource publishes a ready mask with one bit per dispatch lane. The
/// bundle is accepted only when every valid offered lane is ready at every
/// resource. Consumers use [acceptedLanes] to gate their independently typed
/// payload channels, preserving atomicity without requiring those channels to
/// share a payload type.
///
/// Resource ownership, allocation indices, and rollback remain outside this
/// module. This component only defines the common acceptance boundary.
/// {@category Flow Control}
class AtomicDispatchCoordinator<LogicType extends Logic> extends Module {
  /// Number of dense dispatch lanes.
  final int laneCount;

  /// Number of resources participating in the transaction.
  final int resourceCount;

  /// Dense dispatch bundle whose acceptance is coordinated.
  late final ReadyValidInterface<CompactedLanes<LogicType>> dispatch;

  /// One per-lane readiness mask for each resource.
  late final List<Logic> resourceReadyMasks;

  /// One bit per accepted dispatch lane.
  Logic get acceptedLanes => output('acceptedLanes');

  /// One bit per resource that blocks the offered bundle.
  Logic get blockedResources => output('blockedResources');

  /// High when every offered lane is ready at every resource.
  Logic get allResourcesReady => output('allResourcesReady');

  /// High when the offered valid-count is zero or exceeds the lane count.
  Logic get invalidDispatchCount => output('invalidDispatchCount');

  /// Creates an atomic dense-dispatch acceptance boundary.
  AtomicDispatchCoordinator({
    required ReadyValidInterface<CompactedLanes<LogicType>> dispatch,
    required List<Logic> resourceReadyMasks,
    super.name = 'atomic_dispatch_coordinator',
  })  : laneCount = dispatch.data.laneCount,
        resourceCount = resourceReadyMasks.length,
        super(
          definitionName: _atomicDispatchDefinitionName(
              dispatch.data, resourceReadyMasks.length),
        ) {
    if (resourceReadyMasks.isEmpty || dispatch.data.laneCount < 1) {
      throw ArgumentError('Dispatch lanes and resources must be positive.');
    }
    if (resourceReadyMasks
        .any((mask) => mask.width != dispatch.data.laneCount)) {
      throw ArgumentError(
          'Every resource-ready mask must match the dispatch lane count.');
    }
    dispatch.requireProviderComposableWith(ReadyValidContract.irrevocable,
        consumerName: name);

    this.dispatch = addPairInterface(dispatch, PairRole.consumer,
        uniquify: (original) => 'dispatch_$original');
    this.resourceReadyMasks = [
      for (var index = 0; index < resourceReadyMasks.length; index++)
        addInput('resourceReady$index', resourceReadyMasks[index],
            width: laneCount)
    ];
    addOutput('acceptedLanes', width: laneCount);
    addOutput('blockedResources', width: resourceCount);
    addOutput('allResourcesReady');
    addOutput('invalidDispatchCount');

    final countValid = this.dispatch.data.validCount.neq(0) &
        this.dispatch.data.validCount.lte(laneCount);
    final requiredLanes = [
      for (var lane = 0; lane < laneCount; lane++)
        this.dispatch.data.validCount.gt(lane)
    ].rconcat();
    final resourceReady = [
      for (final mask in this.resourceReadyMasks)
        (mask & requiredLanes).eq(requiredLanes)
    ];
    final allReady = resourceReady.rconcat().and() & countValid;
    final blocked =
        [for (final ready in resourceReady) ~ready & countValid].rconcat();
    final accepted = this.dispatch.valid & allReady;

    this.dispatch.ready <= allReady;
    acceptedLanes <= mux(accepted, requiredLanes, Const(0, width: laneCount));
    blockedResources <= blocked;
    allResourcesReady <= allReady;
    invalidDispatchCount <= this.dispatch.valid & ~countValid;
  }
}
