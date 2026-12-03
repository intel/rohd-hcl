// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// age_tracking_test.dart
// Tests wrapping-age and matrix-age selection.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('selects the oldest virtual age across rollover', () async {
    final eligible = Logic(width: 4);
    final ages = List.generate(4, (_) => Logic(width: 4));
    final selector = WrappingAgeSelector(
        eligible: eligible, ages: ages, maximumLiveEntries: 4);
    await selector.build();
    unawaited(Simulator.run());

    eligible.inject(0xf);
    for (final (index, age) in [14, 15, 0, 1].indexed) {
      ages[index].inject(age);
    }
    await Simulator.tick();
    expect(selector.valid.value, LogicValue.one);
    expect(selector.selectedIndex.value.toInt(), 0);
    expect(selector.selectedOneHot.value.toInt(), 0x1);

    eligible.inject(0xc);
    await Simulator.tick();
    expect(selector.selectedIndex.value.toInt(), 2);
    expect(selector.selectedOneHot.value.toInt(), 0x4);
    await Simulator.endSimulation();
  });

  test('rejects an ambiguous wrapping-age capacity', () {
    expect(
        () => WrappingAgeSelector(
            eligible: Logic(width: 4),
            ages: List.generate(4, (_) => Logic(width: 3)),
            maximumLiveEntries: 4),
        throwsArgumentError);
  });

  test('tracks oldest entries through allocation release and replacement',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final allocation = ReadyAndValidInterface<Logic>(Logic(width: 2));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final tracker = AgeMatrixTracker(
        clk: clk,
        reset: reset,
        allocation: allocation,
        release: release,
        entryCount: 4);
    final selector = AgeMatrixSelector(
        eligible: tracker.validEntries, olderThan: tracker.olderThan);
    await tracker.build();
    await selector.build();
    unawaited(Simulator.run());

    reset.inject(1);
    allocation.valid.inject(0);
    allocation.data.inject(0);
    release.valid.inject(0);
    release.data.tag.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    for (final index in [2, 0, 3]) {
      allocation.valid.inject(1);
      allocation.data.inject(index);
      await clk.nextPosedge;
    }
    allocation.valid.inject(0);
    await clk.nextNegedge;
    expect(tracker.validEntries.value.toInt(), 0xd);
    expect(selector.selectedIndex.value.toInt(), 2);

    release.valid.inject(1);
    release.data.tag.inject(2);
    await clk.nextPosedge;
    release.data.tag.inject(0);
    allocation.valid.inject(1);
    allocation.data.inject(0);
    await clk.nextPosedge;
    release.valid.inject(0);
    allocation.valid.inject(0);
    await clk.nextNegedge;

    expect(selector.selectedIndex.value.toInt(), 3,
        reason: 'Replacing slot zero makes it younger than slot three.');
    expect(tracker.duplicateAllocation.previousValue, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('normalizes an inconsistent matrix to one oldest selection', () async {
    final eligible = Logic(width: 2);
    final olderThan = Logic(width: 4);
    final selector =
        AgeMatrixSelector(eligible: eligible, olderThan: olderThan);
    await selector.build();
    unawaited(Simulator.run());

    eligible.inject(0x3);
    olderThan.inject(0x6);
    await Simulator.tick();
    expect(selector.valid.value, LogicValue.one);
    expect(selector.selectedIndex.value.toInt(), 0);
    expect(selector.selectedOneHot.value.toInt(), 0x1);
    expect(selector.multipleOldest.value, LogicValue.one);
    await Simulator.endSimulation();
  });
}
