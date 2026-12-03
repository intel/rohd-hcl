// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// grouped_completion_tracker_test.dart
// Tests for Grouped Completion Tracker.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/completion/grouped_completion_tracker.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('merges independent uop updates into one compressed group', () async {
    final fixture = _GroupedCompletionFixture();
    await fixture.buildAndReset();

    fixture.allocations[0].data.inject(2);
    fixture.allocations[0].valid.inject(1);
    fixture.updates[0].data.groupTag.inject(2);
    fixture.updates[0].data.uopIndex.inject(0);
    fixture.updates[0].data.completed.inject(1);
    fixture.updates[0].valid.inject(1);
    fixture.updates[1].data.groupTag.inject(2);
    fixture.updates[1].data.uopIndex.inject(2);
    fixture.updates[1].data.completed.inject(1);
    fixture.updates[1].data.exception.inject(1);
    fixture.updates[1].valid.inject(1);
    await fixture.clk.nextPosedge;
    fixture.allocations[0].valid.inject(0);
    fixture.updates[0].valid.inject(0);
    fixture.updates[1].valid.inject(0);
    fixture.lookup.inject(2);
    await fixture.clk.nextNegedge;

    expect(fixture.tracker.lookupValid.value, LogicValue.one);
    expect(fixture.tracker.lookupStatus[0].completedMask.value.toInt(), 5);
    expect(fixture.tracker.lookupStatus[0].exceptionMask.value.toInt(), 4);
    expect(fixture.tracker.updateUnallocated.value.toInt(), 0,
        reason: 'Same-cycle allocation makes the group available to updates.');
    await Simulator.endSimulation();
  });

  test('applies release allocation update and cancellation precedence',
      () async {
    final fixture = _GroupedCompletionFixture();
    await fixture.buildAndReset();
    await fixture.allocate(1);
    await fixture.complete(group: 1, uop: 0);

    fixture.release.data.inject(1 << 1);
    fixture.release.valid.inject(1);
    fixture.allocations[0].data.inject(1);
    fixture.allocations[0].valid.inject(1);
    fixture.updates[0].data.groupTag.inject(1);
    fixture.updates[0].data.uopIndex.inject(1);
    fixture.updates[0].data.completed.inject(1);
    fixture.updates[0].data.exception.inject(0);
    fixture.updates[0].data.flush.inject(0);
    fixture.updates[0].valid.inject(1);
    fixture.cancel.data.inject(1 << 1);
    fixture.cancel.valid.inject(1);
    await fixture.clk.nextPosedge;
    fixture.release.valid.inject(0);
    fixture.allocations[0].valid.inject(0);
    fixture.updates[0].valid.inject(0);
    fixture.cancel.valid.inject(0);
    fixture.lookup.inject(1);
    await fixture.clk.nextNegedge;

    expect(fixture.tracker.lookupValid.value, LogicValue.zero);
    expect(fixture.tracker.entryStatus[1].completedMask.value.toInt(), 0,
        reason: 'Cancellation has final priority over allocation and update.');
    await Simulator.endSimulation();
  });
}

class _GroupedCompletionFixture {
  static const capacity = 4;
  static const maxUops = 3;

  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final lookup = Logic(width: 2);
  final allocations = [
    ReadyAndValidInterface(Logic(width: 2)),
    ReadyAndValidInterface(Logic(width: 2)),
  ];
  final updates = [
    ReadyAndValidInterface(
        GroupedCompletionUpdate(groupTagWidth: 2, maxUops: maxUops)),
    ReadyAndValidInterface(
        GroupedCompletionUpdate(groupTagWidth: 2, maxUops: maxUops)),
  ];
  final release = ReadyAndValidInterface(Logic(width: capacity));
  final cancel = ReadyAndValidInterface(Logic(width: capacity));
  late final ReadyValidGroupedCompletionTracker tracker;

  _GroupedCompletionFixture() {
    tracker = ReadyValidGroupedCompletionTracker(
      clk: clk,
      reset: reset,
      allocations: allocations,
      updates: updates,
      releaseMask: release,
      cancellationMask: cancel,
      lookupTags: [lookup],
      capacity: capacity,
      maxUops: maxUops,
    );
  }

  Future<void> buildAndReset() async {
    await tracker.build();
    unawaited(Simulator.run());
    reset.inject(1);
    lookup.inject(0);
    for (final allocation in allocations) {
      allocation.valid.inject(0);
      allocation.data.inject(0);
    }
    for (final update in updates) {
      update.valid.inject(0);
      update.data.inject(0);
    }
    release.valid.inject(0);
    release.data.inject(0);
    cancel.valid.inject(0);
    cancel.data.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
  }

  Future<void> allocate(int tag) async {
    allocations[0].data.inject(tag);
    allocations[0].valid.inject(1);
    await clk.nextPosedge;
    allocations[0].valid.inject(0);
  }

  Future<void> complete({required int group, required int uop}) async {
    updates[0].data.groupTag.inject(group);
    updates[0].data.uopIndex.inject(uop);
    updates[0].data.completed.inject(1);
    updates[0].data.exception.inject(0);
    updates[0].data.flush.inject(0);
    updates[0].valid.inject(1);
    await clk.nextPosedge;
    updates[0].valid.inject(0);
  }
}
