// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// atomic_dispatch_coordinator_test.dart
// Tests for Atomic Dispatch Coordinator.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

CompactedLanes<Logic> _lanes() => CompactedLanes<Logic>(
    TypedLogicArray<Logic, LogicValue>(
        [3], ({name}) => Logic(name: name, width: 8),
        name: 'dispatch_lanes'),
    countWidth: 2);

void main() {
  tearDown(Simulator.reset);

  test('accepts a bundle only when every resource covers every lane', () async {
    final dispatch = ReadyAndValidInterface<CompactedLanes<Logic>>(_lanes());
    final resourceReady = [Logic(width: 3), Logic(width: 3)];
    final coordinator = AtomicDispatchCoordinator(
        dispatch: dispatch, resourceReadyMasks: resourceReady);
    await coordinator.build();
    unawaited(Simulator.run());

    dispatch.valid.inject(1);
    dispatch.data.validCount.inject(2);
    resourceReady[0].inject(0x7);
    resourceReady[1].inject(0x3);
    await Simulator.tick();

    expect(dispatch.ready.value, LogicValue.one);
    expect(coordinator.acceptedLanes.value, LogicValue.ofInt(0x3, 3));
    expect(coordinator.blockedResources.value, LogicValue.ofInt(0, 2));

    resourceReady[1].inject(0x1);
    await Simulator.tick();
    expect(dispatch.ready.value, LogicValue.zero);
    expect(coordinator.acceptedLanes.value, LogicValue.ofInt(0, 3));
    expect(coordinator.blockedResources.value, LogicValue.ofInt(0x2, 2));
    await Simulator.endSimulation();
  });

  test('reports malformed valid counts without accepting the bundle', () async {
    final dispatch = ReadyAndValidInterface<CompactedLanes<Logic>>(_lanes());
    final resourceReady = [Logic(width: 3)];
    final coordinator = AtomicDispatchCoordinator(
        dispatch: dispatch, resourceReadyMasks: resourceReady);
    await coordinator.build();
    unawaited(Simulator.run());

    dispatch.valid.inject(1);
    dispatch.data.validCount.inject(0);
    resourceReady[0].inject(0x7);
    await Simulator.tick();

    expect(dispatch.ready.value, LogicValue.zero);
    expect(coordinator.invalidDispatchCount.value, LogicValue.one);
    await Simulator.endSimulation();
  });
}
