// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_age_matrix_tracker_test.dart
// Tests ordered multi-allocation relative-age tracking.
//
// 2026 August 31
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('orders same-cycle allocations from low to high lane', () async {
    final fixture = _MultiAgeFixture();
    await fixture.buildAndReset();
    expect(fixture.tracker.dumpSystemVerilog(),
        contains('module MultiAgeMatrixTracker_'));

    fixture.allocate([2, 0]);
    await fixture.clk.nextPosedge;
    fixture.clearAllocations();
    fixture.eligible.inject(5);
    await fixture.clk.nextNegedge;

    expect(fixture.tracker.validEntries.value.toInt(), 5);
    expect(fixture.selector.selectedIndex.value.toInt(), 2,
        reason: 'Allocation lane zero is older than lane one.');
    fixture.eligible.inject(1);
    await Simulator.tick();
    expect(fixture.selector.selectedIndex.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('releases and replaces slots as new youngest entries', () async {
    final fixture = _MultiAgeFixture();
    await fixture.buildAndReset();

    fixture.allocate([3, 2]);
    await fixture.clk.nextPosedge;
    fixture.clearAllocations();
    fixture.releaseMask
      ..valid.inject(1)
      ..data.inject(4);
    fixture.allocate([2, 1]);
    await fixture.clk.nextPosedge;
    fixture.clearAllocations();
    fixture.releaseMask.valid.inject(0);
    fixture.eligible.inject(0xe);
    await fixture.clk.nextNegedge;

    expect(fixture.tracker.validEntries.value.toInt(), 0xe);
    expect(fixture.selector.selectedIndex.value.toInt(), 3,
        reason: 'The unreleased owner remains older than both replacements.');
    fixture.eligible.inject(6);
    await Simulator.tick();
    expect(fixture.selector.selectedIndex.value.toInt(), 2,
        reason: 'Lane-zero replacement is older than lane one.');
    await Simulator.endSimulation();
  });

  test('diagnoses duplicate allocation and release mask entries', () async {
    final fixture = _MultiAgeFixture();
    await fixture.buildAndReset();

    fixture.allocate([1, 1]);
    await fixture.clk.nextNegedge;
    expect(fixture.tracker.duplicateAllocations.value.toInt(), 2);
    await fixture.clk.nextPosedge;
    fixture.clearAllocations();
    fixture.releaseMask
      ..valid.inject(1)
      ..data.inject(7);
    await fixture.clk.nextNegedge;
    expect(fixture.tracker.doubleReleaseMask.value.toInt(), 5,
        reason: 'Only live slot one may be released.');
    await fixture.clk.nextPosedge;
    fixture.releaseMask.valid.inject(0);
    expect(fixture.tracker.validEntries.value.toInt(), 0);
    await Simulator.endSimulation();
  });
}

class _MultiAgeFixture {
  static const capacity = 4;
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final allocations = List.generate(
      2,
      (lane) =>
          ReadyAndValidInterface(Logic(name: 'allocation$lane', width: 2)));
  final releaseMask =
      ReadyAndValidInterface(Logic(name: 'releaseMask', width: capacity));
  final eligible = Logic(width: capacity);
  late final MultiAgeMatrixTracker tracker;
  late final AgeMatrixSelector selector;

  _MultiAgeFixture() {
    tracker = MultiAgeMatrixTracker(
        clk: clk,
        reset: reset,
        allocations: allocations,
        releaseMask: releaseMask,
        entryCount: capacity);
    selector =
        AgeMatrixSelector(eligible: eligible, olderThan: tracker.olderThan);
  }

  Future<void> buildAndReset() async {
    await tracker.build();
    await selector.build();
    unawaited(Simulator.run());
    reset.inject(1);
    clearAllocations();
    releaseMask.valid.inject(0);
    releaseMask.data.inject(0);
    eligible.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
  }

  void allocate(List<int> slots) {
    for (var lane = 0; lane < allocations.length; lane++) {
      allocations[lane].valid.inject(1);
      allocations[lane].data.inject(slots[lane]);
    }
  }

  void clearAllocations() {
    for (final allocation in allocations) {
      allocation.valid.inject(0);
      allocation.data.inject(0);
    }
  }
}
