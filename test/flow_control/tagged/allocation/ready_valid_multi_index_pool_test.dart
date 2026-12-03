// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_multi_index_pool_test.dart
// Tests multi-lane ready/valid free-index allocation and release.
//
// 2026 August 30
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('offers unique indices and retains stalled lanes independently',
      () async {
    final fixture = _MultiIndexPoolFixture(capacity: 5);
    await fixture.buildAndReset();

    expect(fixture.allocations[0].data.value.toInt(), 0);
    expect(fixture.allocations[1].data.value.toInt(), 1);
    fixture.allocations[0].ready.inject(0);
    fixture.allocations[1].ready.inject(1);
    await fixture.clk.nextPosedge;

    expect(fixture.pool.retainedAllocationLanes.value.toInt(), 1);
    expect(fixture.allocations[0].data.value.toInt(), 0);
    expect(fixture.allocations[1].data.value.toInt(), 2);
    await fixture.clk.nextPosedge;
    expect(fixture.allocations[0].data.value.toInt(), 0);
    expect(fixture.allocations[1].data.value.toInt(), 3);

    fixture.allocations[0].ready.inject(1);
    await fixture.clk.nextPosedge;
    expect(fixture.pool.allocatedMask.value.toInt(), 0xf);
    expect(fixture.pool.allocatedCount.value.toInt(), 4);
    expect(fixture.allocations[0].data.value.toInt(), 4);
    expect(fixture.allocations[1].valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('reallocates ordered releases and diagnoses duplicate returns',
      () async {
    final fixture = _MultiIndexPoolFixture(capacity: 4);
    await fixture.buildAndReset();
    for (final allocation in fixture.allocations) {
      allocation.ready.inject(1);
    }
    await fixture.clk.nextPosedge;
    await fixture.clk.nextPosedge;
    expect(fixture.pool.exhausted.value, LogicValue.one);

    fixture.releases[0]
      ..valid.inject(1)
      ..data.tag.inject(1);
    fixture.releases[1]
      ..valid.inject(1)
      ..data.tag.inject(1);
    fixture.allocations[0].ready.inject(0);
    fixture.allocations[1].ready.inject(1);
    await fixture.clk.nextNegedge;

    expect(fixture.releases[0].ready.value, LogicValue.one);
    expect(fixture.pool.doubleReleases.value.toInt(), 2);
    expect(fixture.allocations[0].valid.value, LogicValue.one);
    expect(fixture.allocations[0].data.value.toInt(), 1);
    expect(fixture.allocations[1].valid.value, LogicValue.zero);
    await fixture.clk.nextPosedge;
    for (final release in fixture.releases) {
      release.valid.inject(0);
    }
    expect(fixture.allocations[0].data.value.toInt(), 1,
        reason: 'A released and stalled index must remain reserved.');
    expect(fixture.pool.allocatedCount.value.toInt(), 3);
    await Simulator.endSimulation();
  });

  test('supports sparse initial ownership and invalid release diagnostics',
      () async {
    final fixture =
        _MultiIndexPoolFixture(capacity: 3, initiallyAvailableIndices: [1, 2]);
    await fixture.buildAndReset();

    expect(fixture.allocations[0].data.value.toInt(), 1);
    expect(fixture.allocations[1].data.value.toInt(), 2);
    fixture.releases[0]
      ..valid.inject(1)
      ..data.tag.inject(3);
    fixture.releases[1]
      ..valid.inject(1)
      ..data.tag.inject(1);
    await fixture.clk.nextNegedge;
    expect(fixture.pool.invalidReleases.value.toInt(), 1);
    expect(fixture.pool.doubleReleases.value.toInt(), 2);
    expect(fixture.pool.invalidAllocationSelections.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('quiesces retained offers before restoring an ownership snapshot',
      () async {
    final fixture = _MultiIndexPoolFixture(capacity: 4);
    await fixture.buildAndReset();
    expect(fixture.pool.stateTransactionCapabilities,
        same(StateTransactionCapabilities.quiescedHardwareRestore));
    fixture.allocations[0].ready.inject(0);
    fixture.allocations[1].ready.inject(1);
    await fixture.clk.nextPosedge;

    fixture.quiesce.inject(1);
    fixture.restore
      ..valid.inject(1)
      ..data.inject(0xa);
    await fixture.clk.nextNegedge;
    expect(fixture.allocations[0].valid.value, LogicValue.one);
    expect(fixture.restore.ready.value, LogicValue.zero);
    expect(fixture.pool.quiesced.value, LogicValue.zero);

    fixture.allocations[0].ready.inject(1);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    expect(fixture.pool.quiesced.value, LogicValue.one);
    expect(fixture.restore.ready.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    fixture.restore.valid.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.pool.allocatedMask.value.toInt(), 0xa);
    expect(fixture.allocations[0].valid.value, LogicValue.zero);
    expect(fixture.allocations[1].valid.value, LogicValue.zero);

    fixture.allocations[0].ready.inject(0);
    fixture.allocations[1].ready.inject(0);
    fixture.quiesce.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.allocations[0].valid.value, LogicValue.one);
    expect(fixture.allocations[1].valid.value, LogicValue.one);
    expect(fixture.allocations[0].data.value.toInt(), 0);
    expect(fixture.allocations[1].data.value.toInt(), 2);
    await Simulator.endSimulation();
  });

  test('drains releases before accepting restore while quiesced', () async {
    final fixture = _MultiIndexPoolFixture(capacity: 4);
    await fixture.buildAndReset();
    for (final allocation in fixture.allocations) {
      allocation.ready.inject(1);
    }
    await fixture.clk.nextPosedge;
    for (final allocation in fixture.allocations) {
      allocation.ready.inject(0);
    }

    fixture.quiesce.inject(1);
    fixture.releases[0]
      ..valid.inject(1)
      ..data.tag.inject(0);
    fixture.restore
      ..valid.inject(1)
      ..data.inject(0x2);
    await Simulator.tick();
    expect(fixture.releases[0].ready.value, LogicValue.one);
    expect(fixture.restore.ready.value, LogicValue.zero,
        reason: 'An offered release drains before snapshot restoration.');
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    fixture.releases[0].valid.inject(0);
    await Simulator.tick();
    expect(fixture.pool.allocatedMask.value.toInt(), 0x2);
    expect(fixture.restore.ready.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    fixture.restore.valid.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.pool.allocatedMask.value.toInt(), 0x2);
    await Simulator.endSimulation();
  });

  test('demand gates and masks fresh allocation lanes', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final quiesce = Logic();
    final requests = [Logic(), Logic()];
    final masks = [Logic(width: 4), Logic(width: 4)];
    final allocations = [
      ReadyAndValidInterface(Logic(width: 2)),
      ReadyAndValidInterface(Logic(width: 2)),
    ];
    final releases = [
      ReadyAndValidInterface(TagRelease(tagWidth: 2)),
      ReadyAndValidInterface(TagRelease(tagWidth: 2)),
    ];
    final restore = ReadyAndValidInterface(Logic(width: 4));
    final pool = ReadyValidMultiIndexPool(
      clk: clk,
      reset: reset,
      quiesce: quiesce,
      allocations: allocations,
      releases: releases,
      restore: restore,
      capacity: 4,
      allocationRequests: requests,
      allocationMasks: masks,
    );
    await pool.build();
    unawaited(Simulator.run());

    reset.inject(1);
    quiesce.inject(0);
    requests[0].inject(0);
    requests[1].inject(1);
    masks[0].inject(3);
    masks[1].inject(12);
    for (final allocation in allocations) {
      allocation.ready.inject(0);
    }
    for (final release in releases) {
      release
        ..valid.inject(0)
        ..data.tag.inject(0);
    }
    restore
      ..valid.inject(0)
      ..data.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    await clk.nextNegedge;

    expect(allocations[0].valid.value, LogicValue.zero);
    expect(allocations[1].valid.value, LogicValue.one);
    expect(allocations[1].data.value.toInt(), 2);

    // A stalled offer remains stable even after its demand and mask change.
    await clk.nextPosedge;
    requests[1].inject(0);
    masks[1].inject(8);
    await clk.nextNegedge;
    expect(pool.retainedAllocationLanes.value.toInt(), 2);
    expect(allocations[1].valid.value, LogicValue.one);
    expect(allocations[1].data.value.toInt(), 2);

    allocations[1].ready.inject(1);
    await clk.nextPosedge;
    allocations[1].ready.inject(0);
    requests[0].inject(1);
    requests[1].inject(1);
    await clk.nextNegedge;
    expect(allocations[0].data.value.toInt(), 0);
    expect(allocations[1].data.value.toInt(), 3);
    expect(allocations[0].valid.value, LogicValue.one);
    expect(allocations[1].valid.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('withdraws retained offers but still retains a stalled fresh offer',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final quiesce = Logic();
    final request = Logic();
    final mask = Logic(width: 4);
    final withdraw = Logic();
    final allocation = ReadyAndValidInterface(Logic(width: 2));
    final release = ReadyAndValidInterface(TagRelease(tagWidth: 2));
    final restore = ReadyAndValidInterface(Logic(width: 4));
    final pool = ReadyValidMultiIndexPool(
      clk: clk,
      reset: reset,
      quiesce: quiesce,
      allocations: [allocation],
      releases: [release],
      restore: restore,
      capacity: 4,
      allocationRequests: [request],
      allocationMasks: [mask],
      allocationWithdraws: [withdraw],
    );
    await pool.build();
    unawaited(Simulator.run());

    reset.inject(1);
    quiesce.inject(0);
    request.inject(1);
    mask.inject(1);
    withdraw.inject(1);
    allocation.ready.inject(0);
    release
      ..valid.inject(0)
      ..data.tag.inject(0);
    restore
      ..valid.inject(0)
      ..data.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    await clk.nextNegedge;
    expect(allocation.valid.value, LogicValue.one);
    expect(allocation.data.value.toInt(), 0);
    await clk.nextPosedge;
    withdraw.inject(0);
    mask.inject(8);
    await clk.nextNegedge;
    expect(pool.retainedAllocationLanes.value.toInt(), 1);
    expect(allocation.data.value.toInt(), 0);
    expect(pool.availableCount.value.toInt(), 4);

    request.inject(0);
    withdraw.inject(1);
    await Simulator.tick();
    expect(allocation.valid.value, LogicValue.zero);
    expect(pool.availableCount.value.toInt(), 4);
    await clk.nextPosedge;
    withdraw.inject(0);
    expect(pool.retainedAllocationLanes.value.toInt(), 0);
    expect(pool.allocatedMask.value.toInt(), 0);

    request.inject(1);
    mask.inject(8);
    await clk.nextNegedge;
    expect(allocation.valid.value, LogicValue.one);
    expect(allocation.data.value.toInt(), 3);
    withdraw.inject(1);
    allocation.ready.inject(1);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(pool.allocatedMask.value.toInt(), 8);
    await Simulator.endSimulation();
  });
}

class _MultiIndexPoolFixture {
  final int capacity;
  final List<int>? initiallyAvailableIndices;
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final quiesce = Logic();
  late final List<ReadyAndValidInterface<Logic>> allocations;
  late final List<ReadyAndValidInterface<TagRelease>> releases;
  late final ReadyAndValidInterface<Logic> restore;
  late final ReadyValidMultiIndexPool pool;

  _MultiIndexPoolFixture({
    required this.capacity,
    this.initiallyAvailableIndices,
  }) {
    final width = (capacity - 1).bitLength < 1 ? 1 : (capacity - 1).bitLength;
    allocations = List.generate(
        2,
        (lane) => ReadyAndValidInterface(
            Logic(name: 'allocation$lane', width: width)));
    releases = List.generate(
        2,
        (lane) => ReadyAndValidInterface(
            TagRelease(tagWidth: width, name: 'release$lane')));
    restore = ReadyAndValidInterface(
        Logic(name: 'restoreAllocatedMask', width: capacity));
    pool = ReadyValidMultiIndexPool(
      clk: clk,
      reset: reset,
      quiesce: quiesce,
      allocations: allocations,
      releases: releases,
      restore: restore,
      capacity: capacity,
      initiallyAvailableIndices: initiallyAvailableIndices,
    );
  }

  Future<void> buildAndReset() async {
    await pool.build();
    unawaited(Simulator.run());
    reset.inject(1);
    quiesce.inject(0);
    for (final allocation in allocations) {
      allocation.ready.inject(0);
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
