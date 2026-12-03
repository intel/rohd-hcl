// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_lane_tag_allocator_test.dart
// Tests atomic allocation binding for dense counted lanes.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  for (final count in [0, 5]) {
    test('preserves legacy counted-binder behavior for count $count', () async {
      final fixture = _LaneTagAllocatorFixture(capacity: 4);
      await fixture.buildAndReset();
      fixture.upstream.valid.inject(1);
      fixture.upstream.data.validCount.inject(count);
      fixture.upstream.data.consumedMask.inject(count == 0 ? 0 : 15);
      fixture.allocationRequired.inject(count == 0 ? 15 : 5);
      await fixture.clk.nextNegedge;
      expect(fixture.downstream.valid.value, LogicValue.one);
      expect(fixture.downstream.data.validCount.value.toInt(), count);
      expect(fixture.binder.invalidAllocationDemand.value.toInt(),
          count == 0 ? 15 : 0);
      expect(fixture.binder.allocationDemandCount.value.toInt(),
          count == 0 ? 0 : 2);
      fixture.downstream.ready.inject(1);
      await fixture.clk.nextPosedge;
      fixture.upstream.valid.inject(0);
      fixture.downstream.ready.inject(0);
      await fixture.clk.nextNegedge;
      expect(fixture.pool.allocatedCount.value.toInt(), count == 0 ? 0 : 2);
      await Simulator.endSimulation();
    });
  }

  test('binds sparse lane demands to compacted allocation offers', () async {
    final fixture = _LaneTagAllocatorFixture(capacity: 8);
    await fixture.buildAndReset();
    expect(fixture.binder.dumpSystemVerilog(),
        contains('module ReadyValidLaneTagAllocator_'));

    fixture.upstream.valid.inject(1);
    fixture.upstream.data.validCount.inject(4);
    fixture.upstream.data.consumedMask.inject(0xf);
    fixture.allocationRequired.inject(0xa);
    for (var lane = 0; lane < fixture.laneCount; lane++) {
      fixture.upstream.data.lanes.arrayElements[lane].inject(0x20 + lane);
    }
    await fixture.clk.nextNegedge;

    expect(fixture.downstream.valid.value, LogicValue.one);
    expect(fixture.binder.allocationDemandCount.value.toInt(), 2);
    expect(fixture.binder.allocationOfferCount.value.toInt(), 3);
    expect(fixture.binder.insufficientAllocations.value, LogicValue.zero);
    final lanes = fixture.downstream.data.lanes.arrayElements;
    expect(lanes.map((lane) => lane.data.value.toInt()).toList(),
        [0x20, 0x21, 0x22, 0x23]);
    expect(lanes.map((lane) => lane.allocated.value.toInt()).toList(),
        [0, 1, 0, 1]);
    expect(lanes.map((lane) => lane.tag.value.toInt()).toList(), [0, 0, 0, 1]);

    await fixture.clk.nextPosedge;
    expect(fixture.downstream.valid.value, LogicValue.one);
    expect(lanes[1].tag.value.toInt(), 0,
        reason: 'A stalled output must retain its first allocation.');
    expect(lanes[3].tag.value.toInt(), 1);

    fixture.downstream.ready.inject(1);
    await Simulator.tick();
    expect(
        fixture.binder.allocatedMasksAfterLanePrefixes
            .map((mask) => mask.value.toInt())
            .toList(),
        [0, 0, 1, 1, 3]);
    await fixture.clk.nextPosedge;
    fixture.downstream.ready.inject(0);
    fixture.upstream.valid.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.pool.allocatedMask.value.toInt(), 3);
    await Simulator.endSimulation();
  });

  test('ignores and reports demand outside the valid lane count', () async {
    final fixture = _LaneTagAllocatorFixture(capacity: 4);
    await fixture.buildAndReset();

    fixture.upstream.valid.inject(1);
    fixture.upstream.data.validCount.inject(1);
    fixture.upstream.data.consumedMask.inject(1);
    fixture.allocationRequired.inject(9);
    fixture.upstream.data.lanes.arrayElements.first.inject(0x55);
    await fixture.clk.nextNegedge;

    expect(fixture.downstream.valid.value, LogicValue.one);
    expect(fixture.binder.invalidAllocationDemand.value.toInt(), 8);
    expect(fixture.binder.allocationDemandCount.value.toInt(), 1);
    expect(fixture.downstream.data.lanes.arrayElements.first.allocated.value,
        LogicValue.one);
    expect(
        fixture.downstream.data.lanes.arrayElements.first.tag.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('resumes a blocked bundle from a same-cycle release', () async {
    final fixture = _LaneTagAllocatorFixture(capacity: 2);
    await fixture.buildAndReset();
    fixture.downstream.ready.inject(1);

    fixture.upstream.valid.inject(1);
    fixture.upstream.data.validCount.inject(2);
    fixture.upstream.data.consumedMask.inject(3);
    fixture.allocationRequired.inject(3);
    await fixture.clk.nextPosedge;
    fixture.upstream.valid.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.pool.exhausted.value, LogicValue.one);

    fixture.upstream.valid.inject(1);
    fixture.upstream.data.validCount.inject(1);
    fixture.upstream.data.consumedMask.inject(1);
    fixture.allocationRequired.inject(1);
    await Simulator.tick();
    expect(fixture.downstream.valid.value, LogicValue.zero);
    expect(fixture.binder.insufficientAllocations.value, LogicValue.one);

    fixture.releases.first.valid.inject(1);
    fixture.releases.first.data.tag.inject(1);
    await Simulator.tick();
    expect(fixture.downstream.valid.value, LogicValue.one);
    expect(
        fixture.downstream.data.lanes.arrayElements.first.tag.value.toInt(), 1);
    await fixture.clk.nextPosedge;
    expect(fixture.pool.exhausted.value, LogicValue.one,
        reason: 'Same-cycle reallocation keeps the released tag owned.');
    await Simulator.endSimulation();
  });

  test('drains retained allocation offers without accepting payload', () async {
    final fixture = _LaneTagAllocatorFixture(capacity: 4);
    await fixture.buildAndReset();
    fixture.upstream.valid.inject(1);
    fixture.upstream.data.validCount.inject(2);
    fixture.upstream.data.consumedMask.inject(3);
    fixture.allocationRequired.inject(3);
    await fixture.clk.nextNegedge;
    expect(fixture.downstream.valid.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    expect(fixture.downstream.valid.value, LogicValue.one,
        reason: 'The bound output is retained before recovery cancellation.');

    fixture.discardAllocations.inject(1);
    await Simulator.tick();
    expect(fixture.downstream.valid.value, LogicValue.zero);
    expect(fixture.upstream.ready.value, LogicValue.zero);
    expect(
        fixture.allocations
            .map((allocation) => allocation.ready.value.toInt())
            .toList(),
        [1, 1, 1]);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    expect(fixture.pool.allocatedCount.value.toInt(), 3);
    expect(fixture.upstream.valid.value, LogicValue.one,
        reason: 'Discarding offers must not consume the payload bundle.');
    await Simulator.endSimulation();
  });

  test('retains a stalled tag when an earlier allocation lane appears',
      () async {
    final fixture = _LaneTagAllocatorFixture(capacity: 2);
    await fixture.buildAndReset();

    fixture.upstream.valid.inject(1);
    fixture.upstream.data.validCount.inject(1);
    fixture.upstream.data.consumedMask.inject(1);
    fixture.allocationRequired.inject(1);
    fixture.downstream.ready.inject(1);
    await fixture.clk.nextNegedge;
    expect(
        fixture.downstream.data.lanes.arrayElements.first.tag.value.toInt(), 0);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    fixture.upstream.valid.inject(0);
    fixture.downstream.ready.inject(0);
    await Simulator.tick();

    fixture.upstream.valid.inject(1);
    await fixture.clk.nextNegedge;
    final outputLane = fixture.downstream.data.lanes.arrayElements.first;
    expect(outputLane.tag.value.toInt(), 1);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    expect(outputLane.tag.value.toInt(), 1);

    fixture.releases.first
      ..valid.inject(1)
      ..data.tag.inject(0);
    await Simulator.tick();
    expect(fixture.allocations.first.valid.value, LogicValue.one);
    expect(fixture.allocations.first.data.value.toInt(), 0);
    expect(outputLane.tag.value.toInt(), 1,
        reason: 'The newly visible lane-zero offer must not reorder a locked '
            'irrevocable output.');
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    expect(outputLane.tag.value.toInt(), 1);
    expect(fixture.downstream.valid.value, LogicValue.one);
    await Simulator.endSimulation();
  });
}

class _LaneTagAllocatorFixture {
  final int capacity;
  final int laneCount = 4;
  final int allocationLaneCount = 3;
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final quiesce = Logic();
  final discardAllocations = Logic();
  final allocationRequired = Logic(width: 4);
  late final IrrevocableReadyValidInterface<CompactedLanes<Logic>> upstream;
  late final List<ReadyAndValidInterface<Logic>> allocations;
  late final List<ReadyAndValidInterface<TagRelease>> releases;
  late final ReadyAndValidInterface<Logic> restore;
  late final ReadyAndValidInterface<CompactedLanes<AllocatedLane<Logic>>>
      downstream;
  late final ReadyValidMultiIndexPool pool;
  late final ReadyValidLaneTagAllocator<Logic> binder;

  _LaneTagAllocatorFixture({required this.capacity}) {
    final tagWidth =
        (capacity - 1).bitLength < 1 ? 1 : (capacity - 1).bitLength;
    final countWidth = laneCount.bitLength;
    upstream = IrrevocableReadyValidInterface(CompactedLanes(
        TypedLogicArray<Logic, LogicValue>(
            [laneCount], ({name}) => Logic(name: name, width: 8),
            name: 'inputLanes'),
        countWidth: countWidth,
        name: 'inputBundle'));
    allocations = List.generate(
        allocationLaneCount,
        (lane) => ReadyAndValidInterface(
            Logic(name: 'allocation$lane', width: tagWidth)));
    releases = [
      ReadyAndValidInterface(TagRelease(tagWidth: tagWidth, name: 'release'))
    ];
    restore =
        ReadyAndValidInterface(Logic(name: 'restoreMask', width: capacity));
    downstream = ReadyAndValidInterface(CompactedLanes(
        TypedLogicArray<AllocatedLane<Logic>, LogicValue>(
            [laneCount],
            ({name}) => AllocatedLane(Logic(name: 'data', width: 8),
                tagWidth: tagWidth, name: name),
            name: 'outputLanes'),
        countWidth: countWidth,
        name: 'outputBundle'));
    pool = ReadyValidMultiIndexPool(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        allocations: allocations,
        releases: releases,
        restore: restore,
        capacity: capacity);
    binder = ReadyValidLaneTagAllocator(
        clk: clk,
        reset: reset,
        upstream: upstream,
        allocationRequired: allocationRequired,
        allocations: allocations,
        allocationMasksAfterPrefixes:
            pool.allocatedMasksAfterAllocationPrefixes,
        downstream: downstream,
        discardAllocations: discardAllocations);
  }

  Future<void> buildAndReset() async {
    await pool.build();
    await binder.build();
    unawaited(Simulator.run());
    reset.inject(1);
    quiesce.inject(0);
    discardAllocations.inject(0);
    upstream.valid.inject(0);
    upstream.data.validCount.inject(0);
    upstream.data.consumedMask.inject(0);
    allocationRequired.inject(0);
    downstream.ready.inject(0);
    for (final lane in upstream.data.lanes.arrayElements) {
      lane.inject(0);
    }
    for (final release in releases) {
      release.valid.inject(0);
      release.data.tag.inject(0);
    }
    restore.valid.inject(0);
    restore.data.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
  }
}
