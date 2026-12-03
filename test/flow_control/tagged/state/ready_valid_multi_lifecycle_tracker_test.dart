// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_multi_lifecycle_tracker_test.dart
// Tests ordered multi-lane ownership, quarantine, and release.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('allocates owner metadata on ordered lanes and supports lookup',
      () async {
    final fixture = _LifecycleFixture();
    await fixture.buildAndReset();
    expect(fixture.tracker, isA<ReadyValidMultiLifecycleTracker<Logic>>());
    expect(fixture.tracker.dumpSystemVerilog(),
        contains('module ReadyValidMultiLifecycleTracker_'));

    fixture
      ..offerAllocation(0, tag: 1, owner: 10)
      ..offerAllocation(1, tag: 2, owner: 20);
    await fixture.clk.nextNegedge;
    expect(fixture.tracker.liveTags.value.toInt(), 0);
    expect(fixture.tracker.liveTagsAfterUpdates.value.toInt(), 6);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    fixture.clearAllocations();
    await Simulator.tick();

    expect(fixture.tracker.liveTags.value.toInt(), 6);
    expect(fixture.tracker.liveCount.value.toInt(), 2);
    fixture.lookupTags[0].inject(1);
    fixture.lookupTags[1].inject(2);
    await Simulator.tick();
    expect(fixture.tracker.lookupLive.value.toInt(), 3);
    expect(fixture.tracker.lookupData[0].value.toInt(), 10);
    expect(fixture.tracker.lookupData[1].value.toInt(), 20);
    await Simulator.endSimulation();
  });

  test('orders release and colliding replacement allocations', () async {
    final fixture = _LifecycleFixture();
    await fixture.buildAndReset();
    await fixture.allocatePair(
        firstTag: 1, firstOwner: 10, secondTag: 2, secondOwner: 20);

    await fixture.clk.nextNegedge;
    fixture.releaseMask
      ..valid.inject(1)
      ..data.inject(2);
    fixture
      ..offerAllocation(0, tag: 1, owner: 30)
      ..offerAllocation(1, tag: 1, owner: 40);
    await Simulator.tick();
    expect(fixture.tracker.duplicateAllocations.value.toInt(), 2,
        reason: 'Lane zero replaces the release; lane one replaces lane zero.');
    expect(fixture.tracker.liveTagsAfterUpdates.value.toInt(), 6);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    fixture.releaseMask.valid.inject(0);
    fixture.clearAllocations();
    fixture.lookupTags[0].inject(1);
    await Simulator.tick();

    expect(fixture.tracker.liveTags.value.toInt(), 6);
    expect(fixture.tracker.lookupData[0].value.toInt(), 40,
        reason: 'Later allocation lanes win metadata collisions.');
    await Simulator.endSimulation();
  });

  test('cancels same-cycle allocations and quarantines until release',
      () async {
    final fixture = _LifecycleFixture();
    await fixture.buildAndReset();

    await fixture.clk.nextNegedge;
    fixture.offerAllocation(0, tag: 0, owner: 55);
    fixture.cancellationMask
      ..valid.inject(1)
      ..data.inject(5);
    await Simulator.tick();
    expect(fixture.tracker.cancelUnallocatedMask.value.toInt(), 4,
        reason: 'Tag zero is allocated before cancellation; tag two is not.');
    expect(fixture.tracker.liveTagsAfterUpdates.value.toInt(), 1);
    expect(fixture.tracker.canceledTagsAfterUpdates.value.toInt(), 1);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    fixture.clearAllocations();
    fixture.cancellationMask.valid.inject(0);
    await Simulator.tick();
    expect(fixture.tracker.liveTags.value.toInt(), 1);
    expect(fixture.tracker.canceledTags.value.toInt(), 1);

    fixture.quiesce.inject(1);
    fixture.offerAllocation(0, tag: 1, owner: 66);
    fixture.cancellationMask
      ..valid.inject(1)
      ..data.inject(1);
    await Simulator.tick();
    expect(fixture.allocations[0].ready.value, LogicValue.zero);
    expect(fixture.cancellationMask.ready.value, LogicValue.one);
    expect(fixture.tracker.duplicateCancelMask.value.toInt(), 1);

    fixture.cancellationMask.valid.inject(0);
    fixture.releaseMask
      ..valid.inject(1)
      ..data.inject(3);
    await Simulator.tick();
    expect(fixture.releaseMask.ready.value, LogicValue.one);
    expect(fixture.tracker.doubleReleaseMask.value.toInt(), 2);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    fixture.releaseMask.valid.inject(0);
    fixture.clearAllocations();
    await Simulator.tick();
    expect(fixture.tracker.liveTags.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('reports lookup tags outside a non-power-of-two capacity', () async {
    final fixture = _LifecycleFixture();
    await fixture.buildAndReset();
    fixture.lookupTags[0].inject(3);
    fixture.lookupTags[1].inject(0);
    await Simulator.tick();
    expect(fixture.tracker.invalidLookups.value.toInt(), 1);
    expect(fixture.tracker.lookupLive.value.toInt(), 0);
    await Simulator.endSimulation();
  });
}

class _LifecycleFixture {
  static const capacity = 3;
  static const allocationLaneCount = 2;
  static const lookupCount = 2;
  static const tagWidth = 2;
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final quiesce = Logic();
  late final List<ReadyAndValidInterface<Tagged<Logic>>> allocations;
  late final ReadyAndValidInterface<Logic> cancellationMask;
  late final ReadyAndValidInterface<Logic> releaseMask;
  late final List<Logic> lookupTags;
  late final MultiLifecycleTracker<Logic> tracker;

  _LifecycleFixture({MultiLifecycleTrackerFunctor<Logic>? implementation}) {
    allocations = List.generate(
        allocationLaneCount,
        (lane) => ReadyAndValidInterface(Tagged(
            Logic(name: 'owner$lane', width: 8),
            tagWidth: tagWidth,
            name: 'allocation$lane')));
    cancellationMask = ReadyAndValidInterface(
        Logic(name: 'cancellationMask', width: capacity));
    releaseMask =
        ReadyAndValidInterface(Logic(name: 'releaseMask', width: capacity));
    lookupTags = List.generate(
        lookupCount, (port) => Logic(name: 'lookupTag$port', width: tagWidth));
    tracker =
        (implementation ?? readyValidMultiLifecycleTrackerFunctor<Logic>())(
            clk: clk,
            reset: reset,
            quiesce: quiesce,
            allocations: allocations,
            cancellationMask: cancellationMask,
            releaseMask: releaseMask,
            lookupTags: lookupTags,
            capacity: capacity,
            name: 'lifecycle_tracker');
  }

  Future<void> buildAndReset() async {
    await tracker.build();
    unawaited(Simulator.run());
    reset.inject(1);
    quiesce.inject(0);
    for (final allocation in allocations) {
      allocation.valid.inject(0);
      allocation.data.data.inject(0);
      allocation.data.tag.inject(0);
    }
    cancellationMask.valid.inject(0);
    cancellationMask.data.inject(0);
    releaseMask.valid.inject(0);
    releaseMask.data.inject(0);
    for (final tag in lookupTags) {
      tag.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);
  }

  void offerAllocation(int lane, {required int tag, required int owner}) {
    allocations[lane].valid.inject(1);
    allocations[lane].data.tag.inject(tag);
    allocations[lane].data.data.inject(owner);
  }

  void clearAllocations() {
    for (final allocation in allocations) {
      allocation.valid.inject(0);
    }
  }

  Future<void> allocatePair(
      {required int firstTag,
      required int firstOwner,
      required int secondTag,
      required int secondOwner}) async {
    await clk.nextNegedge;
    offerAllocation(0, tag: firstTag, owner: firstOwner);
    offerAllocation(1, tag: secondTag, owner: secondOwner);
    await Simulator.tick();
    expect(allocations[0].ready.value, LogicValue.one);
    expect(allocations[1].ready.value, LogicValue.one);
    await clk.nextPosedge;
    await clk.nextNegedge;
    clearAllocations();
    await Simulator.tick();
  }
}
