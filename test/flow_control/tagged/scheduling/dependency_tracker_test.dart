// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// dependency_tracker_test.dart
// Tests dependency capture, wakeup, and speculative invalidation.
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

  test('captures a matching wakeup and ignores unrelated producers', () async {
    final fixture = _DependencyTrackerFixture();
    await fixture.buildAndReset();
    expect(fixture.tracker.dumpSystemVerilog(),
        contains('module DependencyTracker_'));

    fixture.loadDependency(tag: 2);
    await fixture.clk.nextPosedge;
    fixture.load.valid.inject(0);

    fixture.offerWakeup(0, tag: 1, data: 5);
    await fixture.clk.nextPosedge;
    expect(fixture.tracker.operand.ready.value, LogicValue.zero);

    fixture.offerWakeup(0, tag: 2, data: 9);
    await fixture.clk.nextPosedge;
    fixture.wakeups[0].valid.inject(0);
    expect(fixture.tracker.operand.ready.value, LogicValue.one);
    expect(fixture.tracker.operand.speculative.value, LogicValue.zero);
    expect(fixture.tracker.operand.data.value.toInt(), 9);

    await Simulator.endSimulation();
  });

  test('bypasses wakeup to a dependency loaded in the same cycle', () async {
    final fixture = _DependencyTrackerFixture();
    await fixture.buildAndReset();

    fixture
      ..loadDependency(tag: 3)
      ..offerWakeup(1, tag: 3, data: 11);
    await fixture.clk.nextPosedge;
    fixture.load.valid.inject(0);
    fixture.wakeups[1].valid.inject(0);

    expect(fixture.tracker.operand.tag.value.toInt(), 3);
    expect(fixture.tracker.operand.ready.value, LogicValue.one);
    expect(fixture.tracker.operand.data.value.toInt(), 11);
    await Simulator.endSimulation();
  });

  test('rebusies speculative readiness but preserves confirmed wakeup',
      () async {
    final fixture = _DependencyTrackerFixture();
    await fixture.buildAndReset();

    fixture.loadDependency(tag: 1);
    await fixture.clk.nextPosedge;
    fixture.load.valid.inject(0);
    fixture.offerWakeup(0, tag: 1, data: 6, speculative: true);
    await fixture.clk.nextPosedge;
    fixture.wakeups[0].valid.inject(0);
    expect(fixture.tracker.operand.speculative.value, LogicValue.one);

    fixture.invalidation.valid.inject(1);
    fixture.invalidation.data.tag.inject(1);
    await fixture.clk.nextPosedge;
    fixture.invalidation.valid.inject(0);
    expect(fixture.tracker.rebusied.previousValue, LogicValue.one);
    expect(fixture.tracker.operand.ready.value, LogicValue.zero);

    fixture.offerWakeup(0, tag: 1, data: 7, speculative: true);
    await fixture.clk.nextPosedge;
    fixture.wakeups[0].valid.inject(0);
    fixture.invalidation.valid.inject(1);
    fixture.invalidation.data.tag.inject(1);
    fixture.offerWakeup(1, tag: 1, data: 12);
    await fixture.clk.nextPosedge;
    fixture.invalidation.valid.inject(0);
    fixture.wakeups[1].valid.inject(0);

    expect(fixture.tracker.operand.ready.value, LogicValue.one);
    expect(fixture.tracker.operand.speculative.value, LogicValue.zero);
    expect(fixture.tracker.operand.data.value.toInt(), 12);
    await Simulator.endSimulation();
  });

  test('prefers confirmed wakeup and diagnoses a collision', () async {
    final fixture = _DependencyTrackerFixture();
    await fixture.buildAndReset();

    fixture
      ..loadDependency(tag: 0)
      ..offerWakeup(0, tag: 0, data: 4, speculative: true)
      ..offerWakeup(1, tag: 0, data: 13);
    await fixture.clk.nextPosedge;
    fixture.load.valid.inject(0);

    expect(
        fixture.tracker.multipleMatchingWakeups.previousValue, LogicValue.one);
    expect(fixture.tracker.operand.data.value.toInt(), 13);
    expect(fixture.tracker.operand.speculative.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('matches a load wakeup invalidation reference trace', () async {
    final fixture = _DependencyTrackerFixture();
    await fixture.buildAndReset();
    var expected = (tag: 0, data: 0, ready: false, speculative: false);

    for (var cycle = 0; cycle < 64; cycle++) {
      await fixture.clk.nextNegedge;
      final loading = cycle % 3 != 0;
      final tag = cycle % 4;
      final incomingReady = (cycle & 4) != 0;
      final incomingSpeculative = (cycle & 8) != 0;
      fixture.loadDependency(
          tag: tag,
          data: cycle % 16,
          ready: incomingReady,
          speculative: incomingSpeculative);
      fixture.load.valid.inject(loading ? 1 : 0);
      final active = loading
          ? (
              tag: tag,
              data: cycle % 16,
              ready: incomingReady,
              speculative: incomingSpeculative
            )
          : expected;
      final wakeTag = cycle % 5 == 0 ? (active.tag + 1) % 4 : active.tag;
      final confirmed = (cycle & 1) != 0;
      fixture
        ..offerWakeup(0, tag: wakeTag, data: 5, speculative: true)
        ..offerWakeup(1, tag: wakeTag, data: 11, speculative: !confirmed);
      final invalidating = (cycle & 2) != 0;
      fixture.invalidation
        ..valid.inject(invalidating ? 1 : 0)
        ..data.tag.inject(active.tag);
      final matched =
          wakeTag == active.tag && (!active.ready || active.speculative);
      final rebusied = invalidating &&
          active.ready &&
          active.speculative &&
          !(matched && confirmed);
      var next = active;
      if (matched && confirmed) {
        next = (tag: active.tag, data: 11, ready: true, speculative: false);
      } else if (rebusied) {
        next = (
          tag: active.tag,
          data: active.data,
          ready: false,
          speculative: false
        );
      } else if (matched) {
        next = (tag: active.tag, data: 5, ready: true, speculative: true);
      }
      await Simulator.tick();
      expect(fixture.tracker.operand.data.value.toInt(), expected.data,
          reason: 'Cycle $cycle must not bypass the state register.');
      expect(fixture.tracker.rebusied.value.toBool(), rebusied);
      expect(fixture.tracker.multipleMatchingWakeups.value.toBool(), matched);
      await fixture.clk.nextPosedge;
      expected = next;
      expect(fixture.tracker.operand.tag.value.toInt(), expected.tag);
      expect(fixture.tracker.operand.data.value.toInt(), expected.data);
      expect(fixture.tracker.operand.ready.value.toBool(), expected.ready);
      expect(fixture.tracker.operand.speculative.value.toBool(),
          expected.speculative);
    }
    await Simulator.endSimulation();
  });
}

class _DependencyTrackerFixture {
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final load = ReadyAndValidInterface<DependencyOperand<Logic>>(
      DependencyOperand(Logic(name: 'operandData', width: 4), tagWidth: 2));
  final wakeups = List.generate(
      2,
      (index) => ReadyAndValidInterface<WakeupEvent<Logic>>(
          WakeupEvent(Logic(name: 'wakeupData$index', width: 4), tagWidth: 2)));
  final invalidation = ReadyAndValidInterface<WakeupInvalidation>(
      WakeupInvalidation(tagWidth: 2));
  late final DependencyTracker<Logic> tracker = DependencyTracker(
      clk: clk,
      reset: reset,
      load: load,
      wakeups: wakeups,
      invalidation: invalidation);

  Future<void> buildAndReset() async {
    await tracker.build();
    unawaited(Simulator.run());
    reset.inject(1);
    load.valid.inject(0);
    load.data.data.inject(0);
    load.data.tag.inject(0);
    load.data.ready.inject(0);
    load.data.speculative.inject(0);
    invalidation.valid.inject(0);
    invalidation.data.tag.inject(0);
    for (final wakeup in wakeups) {
      wakeup.valid.inject(0);
      wakeup.data.data.inject(0);
      wakeup.data.tag.inject(0);
      wakeup.data.speculative.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);
  }

  void loadDependency(
      {required int tag,
      int data = 0,
      bool ready = false,
      bool speculative = false}) {
    load.valid.inject(1);
    load.data.data.inject(data);
    load.data.tag.inject(tag);
    load.data.ready.inject(ready ? 1 : 0);
    load.data.speculative.inject(speculative ? 1 : 0);
  }

  void offerWakeup(int lane,
      {required int tag, required int data, bool speculative = false}) {
    wakeups[lane].valid.inject(1);
    wakeups[lane].data.data.inject(data);
    wakeups[lane].data.tag.inject(tag);
    wakeups[lane].data.speculative.inject(speculative ? 1 : 0);
  }
}
