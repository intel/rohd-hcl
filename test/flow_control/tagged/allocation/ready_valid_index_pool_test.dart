// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_index_pool_test.dart
// Tests ready/valid free-index allocation and release.
//
// 2026 August 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

List<Logic> _highestFreeIndex(
        {required List<Logic> available,
        required Logic accepted,
        required Logic clk,
        required Logic reset,
        required String name}) =>
    List.generate(
        available.length,
        (index) =>
            available[index] &
            ~available
                .skip(index + 1)
                .fold<Logic>(Const(0), (higher, bit) => higher | bit));

ReadyValidIndexAllocator _asIndexAllocator(
        ReadyValidIndexAllocator allocator) =>
    allocator;

List<Logic> _observeAcceptedCandidates({
  required List<Logic> available,
  required Logic accepted,
  required Logic clk,
  required Logic reset,
  required String name,
}) {
  final preferHigh = Logic(name: '${name}_prefer_high');
  Sequential(clk, reset: reset, resetValues: {
    preferHigh: 0
  }, [
    If(accepted, then: [preferHigh < available.first]),
  ]);
  final low = lowestFreeIndexAllocationGenerator(
      available: available,
      accepted: accepted,
      clk: clk,
      reset: reset,
      name: '${name}_low');
  final high = _highestFreeIndex(
      available: available,
      accepted: accepted,
      clk: clk,
      reset: reset,
      name: '${name}_high');
  return [
    for (var index = 0; index < available.length; index++)
      mux(preferHigh, high[index], low[index]),
  ];
}

List<Logic> _emptyGrant({
  required List<Logic> available,
  required Logic accepted,
  required Logic clk,
  required Logic reset,
  required String name,
}) =>
    [for (final _ in available) Const(0)];

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('allocates, retains, releases, and diagnoses invalid returns', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final allocation =
        IrrevocableReadyValidInterface<Logic>(Logic(name: 'index', width: 2));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final pool = ReadyValidIndexPool(
        clk: clk,
        reset: reset,
        allocation: allocation,
        release: release,
        capacity: 3);
    await pool.build();
    unawaited(Simulator.run());

    reset.inject(1);
    allocation.ready.inject(0);
    release.valid.inject(0);
    release.data.tag.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    expect(allocation.valid.value, LogicValue.one);
    expect(allocation.data.value.toInt(), 0);
    await clk.nextPosedge;
    release.valid.inject(1);
    release.data.tag.inject(2);
    await clk.nextPosedge;
    expect(allocation.data.previousValue!.toInt(), 0,
        reason: 'A stalled allocation offer must remain stable.');
    expect(pool.doubleRelease.previousValue, LogicValue.one);

    release.valid.inject(0);
    allocation.ready.inject(1);
    await clk.nextPosedge;
    expect(pool.allocatedCount.value.toInt(), 1);
    expect(allocation.data.value.toInt(), 1);

    await clk.nextPosedge;
    expect(pool.allocatedCount.value.toInt(), 2);
    expect(allocation.data.value.toInt(), 2);
    await clk.nextPosedge;
    expect(pool.allocatedCount.value.toInt(), 3);
    expect(pool.exhausted.value, LogicValue.one);
    expect(allocation.valid.value, LogicValue.zero);

    allocation.ready.inject(0);
    release.valid.inject(1);
    release.data.tag.inject(0);
    await clk.nextPosedge;
    expect(pool.allocatedCount.value.toInt(), 2);
    expect(allocation.valid.value, LogicValue.one);
    expect(allocation.data.value.toInt(), 0);

    await clk.nextPosedge;
    expect(pool.doubleRelease.previousValue, LogicValue.one);
    release.data.tag.inject(3);
    await clk.nextPosedge;
    expect(pool.invalidRelease.previousValue, LogicValue.one);
    expect(pool.allocatedCount.value.toInt(), 2);
    await Simulator.endSimulation();
  });

  test('reallocates a released index while exhausted', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final allocation =
        IrrevocableReadyValidInterface<Logic>(Logic(name: 'index'));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 1));
    final pool = ReadyValidIndexPool(
      clk: clk,
      reset: reset,
      allocation: allocation,
      release: release,
      capacity: 1,
    );
    await pool.build();
    unawaited(Simulator.run());

    reset.inject(1);
    allocation.ready.inject(1);
    release.valid.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    await clk.nextPosedge;
    expect(pool.exhausted.value, LogicValue.one);
    release
      ..valid.inject(1)
      ..data.tag.inject(0);
    await clk.nextNegedge;
    expect(allocation.valid.value, LogicValue.one);
    expect(allocation.data.value.toInt(), 0);
    await clk.nextPosedge;
    release.valid.inject(0);
    expect(pool.exhausted.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('example: bitmap pool returns the lowest available index', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final allocation = ReadyAndValidInterface<Logic>(Logic(width: 3));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 3));
    final pool = ReadyValidIndexPool(
      clk: clk,
      reset: reset,
      allocation: allocation,
      release: release,
      capacity: 8,
    );
    await pool.build();
    unawaited(Simulator.run());

    reset.put(1);
    allocation.ready.put(1);
    release.valid.put(0);
    await clk.nextPosedge;
    reset.put(0);

    for (var expected = 0; expected < 3; expected++) {
      expect(allocation.valid.value, LogicValue.one);
      expect(allocation.data.value.toInt(), expected);
      await clk.nextPosedge;
    }

    release
      ..valid.put(1)
      ..data.tag.put(1);
    await clk.nextNegedge;
    expect(allocation.data.value.toInt(), 1,
        reason: 'a valid release is eligible for same-cycle reallocation');
    await clk.nextPosedge;
    release.valid.put(0);
    expect(allocation.valid.value, LogicValue.one);
    expect(allocation.data.value.toInt(), 3);
    await Simulator.endSimulation();
  });

  test('restores only its configured initially available indices on reset',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final allocation = ReadyAndValidInterface<Logic>(Logic(width: 2));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final pool = ReadyValidIndexPool(
      clk: clk,
      reset: reset,
      allocation: allocation,
      release: release,
      capacity: 4,
      initiallyAvailableIndices: [1, 3],
    );
    await pool.build();
    unawaited(Simulator.run());

    reset.inject(1);
    allocation.ready.inject(1);
    release.valid.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    expect(pool.availableCount.value.toInt(), 2);
    expect(allocation.valid.value, LogicValue.one);
    expect(allocation.data.value.toInt(), 1);
    await clk.nextPosedge;
    expect(allocation.data.value.toInt(), 3);
    await clk.nextPosedge;
    expect(pool.exhausted.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('uses a caller-selected free-index allocation policy', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final allocation = ReadyAndValidInterface<Logic>(Logic(width: 2));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final pool = ReadyValidIndexPool(
      clk: clk,
      reset: reset,
      allocation: allocation,
      release: release,
      capacity: 4,
      allocationGenerator: _highestFreeIndex,
      allocationPolicyName: 'highestFree',
    );
    final allocator = _asIndexAllocator(pool);
    await pool.build();
    unawaited(Simulator.run());

    reset.inject(1);
    allocation.ready.inject(1);
    release.valid.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    expect(allocation.data.value.toInt(), 3);
    await clk.nextPosedge;
    expect(allocation.data.value.toInt(), 2);
    expect(allocator.availableCount.value.toInt(), 3);
    await Simulator.endSimulation();
  });

  // The retained tag is still free until acceptance and must remain visible to
  // a scalar callback which updates policy state on that acceptance.
  test('preserves retained candidates for scalar policy state', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final allocation = ReadyAndValidInterface(Logic(width: 2));
    final release = ReadyAndValidInterface(TagRelease(tagWidth: 2));
    final pool = ReadyValidIndexPool(
      clk: clk,
      reset: reset,
      allocation: allocation,
      release: release,
      capacity: 3,
      allocationGenerator: _observeAcceptedCandidates,
      allocationPolicyName: 'observeCandidates',
    );
    await pool.build();
    Simulator.setMaxSimTime(200);
    unawaited(Simulator.run());
    reset.inject(1);
    allocation.ready.inject(0);
    release.valid.inject(0);
    release.data.tag.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(allocation.data.value.toInt(), 0);
    allocation.ready.inject(1);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(pool.allocatedMask.value.toInt(), 1);
    expect(allocation.data.value.toInt(), 2,
        reason: 'The policy observed the retained tag as free at acceptance.');
    await Simulator.endSimulation();
  });

  test('preserves scalar empty-grant fallback without tightening validity',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final allocation = ReadyAndValidInterface(Logic(width: 2));
    final release = ReadyAndValidInterface(TagRelease(tagWidth: 2));
    final pool = ReadyValidIndexPool(
      clk: clk,
      reset: reset,
      allocation: allocation,
      release: release,
      capacity: 3,
      allocationGenerator: _emptyGrant,
      allocationPolicyName: 'emptyGrant',
    );
    await pool.build();
    Simulator.setMaxSimTime(200);
    unawaited(Simulator.run());
    reset.inject(1);
    allocation.ready.inject(1);
    release.valid.inject(0);
    release.data.tag.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    for (var cycle = 0; cycle < 3; cycle++) {
      await clk.nextNegedge;
      expect(allocation.valid.value, LogicValue.one);
      expect(allocation.data.value.toInt(), 0);
      await clk.nextPosedge;
      expect(pool.allocatedCount.value.toInt(), 1);
    }
    await Simulator.endSimulation();
  });
}
