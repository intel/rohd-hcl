// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_tag_generation_tracker_test.dart
// Tests parallel generation stamping and stale identity rejection.
//
// 2026 August 31
// Author: Desmond Kirkpatrick <desmond.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('stamps and validates parallel tags through release and wrap', () async {
    const capacity = 3;
    const generationWidth = 2;
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final releaseMask =
        ReadyAndValidInterface(Logic(name: 'releaseMask', width: capacity));
    final allocationTags =
        List.generate(2, (port) => Logic(name: 'allocationTag$port', width: 2));
    final observed = List.generate(
        3,
        (port) => GenerationalTag(
            tagWidth: 2,
            generationWidth: generationWidth,
            name: 'observed$port'));
    final tracker = MultiTagGenerationTracker(
        clk: clk,
        reset: reset,
        releaseMask: releaseMask,
        allocationTags: allocationTags,
        observedIdentities: observed,
        capacity: capacity,
        generationWidth: generationWidth);
    await tracker.build();
    expect(tracker.dumpSystemVerilog(),
        contains('module MultiTagGenerationTracker_'));
    unawaited(Simulator.run());

    reset.inject(1);
    releaseMask.valid.inject(0);
    releaseMask.data.inject(0);
    allocationTags[0].inject(1);
    allocationTags[1].inject(2);
    observed[0].tag.inject(1);
    observed[0].generation.inject(0);
    observed[1].tag.inject(1);
    observed[1].generation.inject(1);
    observed[2].tag.inject(3);
    observed[2].generation.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    await clk.nextNegedge;

    expect(tracker.allocationGenerations[0].value.toInt(), 0);
    expect(tracker.allocationGenerations[1].value.toInt(), 0);
    expect(tracker.observedCurrent.value.toInt(), 1);
    expect(tracker.observedCurrentAfterRelease.value.toInt(), 1);
    expect(tracker.invalidObservedTags.value.toInt(), 4);

    releaseMask
      ..valid.inject(1)
      ..data.inject(2);
    await Simulator.tick();
    expect(tracker.allocationGenerations[0].value.toInt(), 1);
    expect(tracker.allocationGenerations[1].value.toInt(), 0);
    expect(tracker.observedCurrent.value.toInt(), 1,
        reason: 'Pre-release validity can gate completion acceptance.');
    expect(tracker.observedCurrentAfterRelease.value.toInt(), 2,
        reason: 'The old generation is stale on the release edge.');
    expect(tracker.currentGenerations[1].value.toInt(), 0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    releaseMask.valid.inject(0);
    await Simulator.tick();
    expect(tracker.currentGenerations[1].value.toInt(), 1);

    for (var release = 0; release < 3; release++) {
      releaseMask.valid.inject(1);
      await Simulator.tick();
      await clk.nextPosedge;
      await clk.nextNegedge;
      releaseMask.valid.inject(0);
      await Simulator.tick();
    }
    expect(tracker.currentGenerations[1].value.toInt(), 0,
        reason: 'Generation arithmetic wraps at its configured width.');
    expect(tracker.observedCurrent.value.toInt(), 1);

    allocationTags[0].inject(3);
    await Simulator.tick();
    expect(tracker.invalidAllocationTags.value.toInt(), 1);
    await Simulator.endSimulation();
  });

  test('single-tag validation exposes pre- and post-release views', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final release =
        ReadyAndValidInterface(TagRelease(tagWidth: 2, name: 'release'));
    final lookupTag = Logic(width: 2);
    final observed =
        GenerationalTag(tagWidth: 2, generationWidth: 2, name: 'observed');
    final tracker = TagGenerationTracker(
        clk: clk,
        reset: reset,
        release: release,
        lookupTag: lookupTag,
        observedIdentity: observed,
        capacity: 3,
        generationWidth: 2);
    await tracker.build();
    unawaited(Simulator.run());

    reset.inject(1);
    release.valid.inject(0);
    release.data.tag.inject(0);
    lookupTag.inject(1);
    observed.tag.inject(1);
    observed.generation.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    await clk.nextNegedge;
    expect(tracker.observedCurrent.value, LogicValue.one);
    expect(tracker.allocationGeneration.value.toInt(), 0);

    release
      ..valid.inject(1)
      ..data.tag.inject(1);
    await Simulator.tick();
    expect(tracker.observedCurrent.value, LogicValue.one);
    expect(tracker.observedCurrentAfterRelease.value, LogicValue.zero);
    expect(tracker.allocationGeneration.value.toInt(), 1);
    await Simulator.endSimulation();
  });
}
