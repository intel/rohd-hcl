// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_lifecycle_tracker_test.dart
// Tests tagged lifecycle ownership and cancellation quarantine.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('tracks owner metadata and quarantines cancellation until release',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final allocation = ReadyAndValidInterface<Tagged<Logic>>(
        Tagged(Logic(name: 'owner', width: 4), tagWidth: 2));
    final cancel = ReadyAndValidInterface<TagCancel>(TagCancel(tagWidth: 2));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final lookupTag = Logic(width: 2);
    final tracker = TaggedLifecycleTracker(
        clk: clk,
        reset: reset,
        allocation: allocation,
        cancel: cancel,
        release: release,
        lookupTag: lookupTag,
        capacity: 3);
    await tracker.build();
    unawaited(Simulator.run());

    reset.inject(1);
    allocation.valid.inject(0);
    allocation.data.tag.inject(0);
    allocation.data.data.inject(0);
    cancel.valid.inject(0);
    cancel.data.tag.inject(0);
    cancel.data.reason.inject(0);
    release.valid.inject(0);
    release.data.tag.inject(0);
    lookupTag.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    allocation.valid.inject(1);
    allocation.data.tag.inject(1);
    allocation.data.data.inject(9);
    await clk.nextPosedge;
    allocation.valid.inject(0);
    lookupTag.inject(1);
    await clk.nextPosedge;
    expect(tracker.lookupLive.value, LogicValue.one);
    expect(tracker.lookupCanceled.value, LogicValue.zero);
    expect(tracker.lookupData.value.toInt(), 9);
    expect(tracker.liveCount.value.toInt(), 1);

    cancel.valid.inject(1);
    cancel.data.tag.inject(1);
    cancel.data.reason.inject(1);
    await clk.nextPosedge;
    cancel.valid.inject(0);
    expect(tracker.lookupLive.value, LogicValue.one,
        reason: 'Cancellation must not make the tag reusable.');
    expect(tracker.lookupCanceled.value, LogicValue.one);
    expect(tracker.liveCount.value.toInt(), 1);

    release.valid.inject(1);
    release.data.tag.inject(1);
    await clk.nextPosedge;
    release.valid.inject(0);
    expect(tracker.lookupLive.value, LogicValue.zero);
    expect(tracker.lookupCanceled.value, LogicValue.zero);
    expect(tracker.liveCount.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test(
      'reports invalid transitions and supports release allocation replacement',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final allocation = ReadyAndValidInterface<Tagged<Logic>>(
        Tagged(Logic(name: 'owner', width: 4), tagWidth: 2));
    final cancel = ReadyAndValidInterface<TagCancel>(TagCancel(tagWidth: 2));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final lookupTag = Logic(width: 2);
    final tracker = TaggedLifecycleTracker(
        clk: clk,
        reset: reset,
        allocation: allocation,
        cancel: cancel,
        release: release,
        lookupTag: lookupTag,
        capacity: 3);
    await tracker.build();
    unawaited(Simulator.run());

    reset.inject(1);
    allocation.valid.inject(0);
    allocation.data.tag.inject(0);
    allocation.data.data.inject(0);
    cancel.valid.inject(0);
    cancel.data.tag.inject(0);
    cancel.data.reason.inject(0);
    release.valid.inject(0);
    release.data.tag.inject(0);
    lookupTag.inject(2);
    await clk.nextPosedge;
    reset.inject(0);

    cancel.valid.inject(1);
    cancel.data.tag.inject(2);
    release.valid.inject(1);
    release.data.tag.inject(2);
    await clk.nextPosedge;
    expect(tracker.cancelUnallocated.previousValue, LogicValue.one);
    expect(tracker.doubleRelease.previousValue, LogicValue.one);

    cancel.valid.inject(0);
    release.valid.inject(0);
    allocation.valid.inject(1);
    allocation.data.tag.inject(2);
    allocation.data.data.inject(3);
    await clk.nextPosedge;

    release.valid.inject(1);
    release.data.tag.inject(2);
    allocation.data.data.inject(12);
    await clk.nextPosedge;
    allocation.valid.inject(0);
    release.valid.inject(0);
    expect(tracker.duplicateAllocation.previousValue, LogicValue.zero);
    expect(tracker.lookupLive.value, LogicValue.one);
    expect(tracker.lookupData.value.toInt(), 12);
    expect(tracker.liveCount.value.toInt(), 1);
    await Simulator.endSimulation();
  });

  test('quarantines an accepted mask of live tags atomically', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final allocation = ReadyAndValidInterface<Tagged<Logic>>(
        Tagged(Logic(name: 'owner', width: 4), tagWidth: 2));
    final cancel = ReadyAndValidInterface<TagCancel>(TagCancel(tagWidth: 2));
    final cancellationMask =
        ReadyAndValidInterface<Logic>(Logic(name: 'cancelMask', width: 3));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final lookupTag = Logic(width: 2);
    final tracker = TaggedLifecycleTracker(
        clk: clk,
        reset: reset,
        allocation: allocation,
        cancel: cancel,
        cancellationMask: cancellationMask,
        release: release,
        lookupTag: lookupTag,
        capacity: 3);
    await tracker.build();
    unawaited(Simulator.run());

    reset.inject(1);
    allocation.valid.inject(0);
    allocation.data.tag.inject(0);
    allocation.data.data.inject(0);
    cancel.valid.inject(0);
    cancel.data.tag.inject(0);
    cancel.data.reason.inject(0);
    cancellationMask.valid.inject(0);
    cancellationMask.data.inject(0);
    release.valid.inject(0);
    release.data.tag.inject(0);
    lookupTag.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    allocation.valid.inject(1);
    allocation.data.tag.inject(0);
    allocation.data.data.inject(4);
    await clk.nextPosedge;
    allocation.data.tag.inject(2);
    allocation.data.data.inject(12);
    await clk.nextPosedge;
    allocation.valid.inject(0);

    cancellationMask.valid.inject(1);
    cancellationMask.data.inject(0x5);
    await clk.nextPosedge;
    cancellationMask.valid.inject(0);
    expect(tracker.liveTags.value.toInt(), 0x5);
    expect(tracker.canceledTags.value.toInt(), 0x5);
    expect(tracker.entryData[0].value.toInt(), 4);
    expect(tracker.entryData[2].value.toInt(), 12);
    await Simulator.endSimulation();
  });
}
