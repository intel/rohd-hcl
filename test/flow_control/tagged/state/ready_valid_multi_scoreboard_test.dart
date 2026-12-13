// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_multi_scoreboard_test.dart
// Tests ordered multi-lane scoreboard updates and diagnostics.
//
// 2026 August 31
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('applies ready before ordered busy updates', () async {
    final fixture = _MultiScoreboardFixture();
    await fixture.buildAndReset();
    expect(fixture.scoreboard.dumpSystemVerilog(),
        contains('module ReadyValidMultiScoreboard_'));

    fixture
      ..offerBusy(0, 1)
      ..offerBusy(1, 3)
      ..queries[0].inject(1)
      ..queries[1].inject(3);
    await Simulator.tick();
    expect(fixture.scoreboard.queryBusy.value.toInt(), 3);
    expect(fixture.scoreboard.busyResourcesAfterUpdates.value.toInt(), 0x0a);
    await fixture.clk.nextPosedge;
    fixture.clearOffers();
    await fixture.clk.nextNegedge;
    expect(fixture.scoreboard.busyResources.value.toInt(), 0x0a);

    fixture
      ..offerReady(0, 1)
      ..offerBusy(0, 1)
      ..queries[0].inject(1);
    await Simulator.tick();
    expect(fixture.scoreboard.queryBusy.value[0], LogicValue.one);
    expect(fixture.scoreboard.duplicateReady.value[0], LogicValue.zero);
    expect(fixture.scoreboard.duplicateBusy.value[0], LogicValue.zero,
        reason: 'A ready update permits same-edge replacement allocation.');
    await fixture.clk.nextPosedge;
    fixture.clearOffers();
    await fixture.clk.nextNegedge;
    expect(fixture.scoreboard.busyResources.value.toInt(), 0x0a);
    await Simulator.endSimulation();
  });

  test('diagnoses collisions and invalid tags per lane', () async {
    final fixture = _MultiScoreboardFixture();
    await fixture.buildAndReset();

    fixture
      ..offerBusy(0, 2)
      ..offerBusy(1, 2);
    await Simulator.tick();
    expect(fixture.scoreboard.duplicateBusy.value[0], LogicValue.zero);
    expect(fixture.scoreboard.duplicateBusy.value[1], LogicValue.one);
    await fixture.clk.nextPosedge;
    fixture.clearOffers();
    await fixture.clk.nextNegedge;

    fixture
      ..offerReady(0, 2)
      ..offerReady(1, 2);
    await Simulator.tick();
    expect(fixture.scoreboard.duplicateReady.value[0], LogicValue.zero);
    expect(fixture.scoreboard.duplicateReady.value[1], LogicValue.one);

    fixture
      ..clearOffers()
      ..offerBusy(1, 7)
      ..offerReady(0, 6)
      ..queries[2].inject(7);
    await Simulator.tick();
    expect(fixture.scoreboard.invalidBusy.value[1], LogicValue.one);
    expect(fixture.scoreboard.invalidReady.value[0], LogicValue.one);
    expect(fixture.scoreboard.invalidQueries.value[2], LogicValue.one);
    expect(fixture.scoreboard.queryBusy.value[2], LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('atomically restores the complete busy bitmap', () async {
    final restore = ReadyAndValidInterface(Logic(width: 5));
    final fixture = _MultiScoreboardFixture(restore: restore);
    await fixture.buildAndReset();

    fixture
      ..offerBusy(0, 1)
      ..offerBusy(1, 3);
    await fixture.clk.nextPosedge;
    fixture.clearOffers();
    await fixture.clk.nextNegedge;
    expect(fixture.scoreboard.busyResources.value.toInt(), 0x0a);

    restore
      ..valid.inject(1)
      ..data.inject(0x14);
    await Simulator.tick();
    expect(restore.ready.value, LogicValue.one);
    expect(fixture.scoreboard.busyResourcesAfterUpdates.value.toInt(), 0x14);
    await fixture.clk.nextPosedge;
    restore.valid.inject(0);
    await fixture.clk.nextNegedge;

    expect(fixture.scoreboard.busyResources.value.toInt(), 0x14);
    await Simulator.endSimulation();
  });
}

class _MultiScoreboardFixture {
  static const capacity = 5;
  static const tagWidth = 3;

  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final busy = List.generate(
      2,
      (lane) =>
          ReadyAndValidInterface(Logic(name: 'busyTag$lane', width: tagWidth)));
  final ready = List.generate(
      2,
      (lane) => ReadyAndValidInterface(
          TagRelease(tagWidth: tagWidth, name: 'readyTag$lane')));
  final queries =
      List.generate(3, (port) => Logic(name: 'queryTag$port', width: tagWidth));
  late final ReadyValidMultiScoreboard scoreboard;

  _MultiScoreboardFixture({ReadyValidInterface<Logic>? restore}) {
    scoreboard = ReadyValidMultiScoreboard(
        clk: clk,
        reset: reset,
        markBusy: busy,
        markReady: ready,
        queryTags: queries,
        capacity: capacity,
        restore: restore);
  }

  Future<void> buildAndReset() async {
    await scoreboard.build();
    unawaited(Simulator.run());
    reset.inject(1);
    clearOffers();
    for (final query in queries) {
      query.inject(0);
    }
    scoreboard.restore
      ?..valid.inject(0)
      ..data.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
  }

  void offerBusy(int lane, int tag) {
    busy[lane]
      ..valid.inject(1)
      ..data.inject(tag);
  }

  void offerReady(int lane, int tag) {
    ready[lane]
      ..valid.inject(1)
      ..data.tag.inject(tag);
  }

  void clearOffers() {
    for (final update in busy) {
      update
        ..valid.inject(0)
        ..data.inject(0);
    }
    for (final update in ready) {
      update
        ..valid.inject(0)
        ..data.tag.inject(0);
    }
  }
}
