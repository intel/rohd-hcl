// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// lane_compactor_core_test.dart
// Tests protocol-neutral lane compaction cores.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

MaskedLanes<Logic> _maskedLanes(int count, String name) => MaskedLanes<Logic>(
      LogicArray([count], 8, name: '${name}_lanes'),
      Logic(name: '${name}_mask', width: count),
      name: name,
    );

void main() {
  tearDown(Simulator.reset);

  test('combinational core stably compacts a full power-of-two mask', () async {
    final input = _maskedLanes(4, 'input');
    final core = LaneCompactor<Logic>(
      maskedLanes: input,
      countWidth: widthFor(4 + 1),
    );
    await core.build();
    unawaited(Simulator.run());

    for (var lane = 0; lane < 4; lane++) {
      input.lanes.arrayElements[lane].inject(0x10 + lane);
    }
    input.validMask.inject(0xd);
    await Simulator.tick();

    expect(core.compactedLanes.validCount.value.toInt(), 3);
    expect(core.compactedLanes.consumedMask.value.toInt(), 0xd);
    expect(
      core.compactedLanes.lanes.arrayElements
          .map((lane) => lane.value.toInt())
          .toList(),
      [0x10, 0x12, 0x13, 0],
    );
    await Simulator.endSimulation();
  });

  test('scheduled core retains and replaces compacted results', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final capture = Logic();
    final releaseAction = Logic();
    final input = _maskedLanes(2, 'input');
    final core = ScheduledLaneCompactor<Logic>(
      clk: clk,
      reset: reset,
      maskedLanes: input,
      capture: capture,
      release: releaseAction,
      countWidth: widthFor(2 + 1),
    );
    await core.build();
    unawaited(Simulator.run());

    reset.inject(1);
    capture.inject(0);
    releaseAction.inject(0);
    input.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    input.lanes.arrayElements[0].inject(0x11);
    input.lanes.arrayElements[1].inject(0x22);
    input.validMask.inject(3);
    capture.inject(1);
    await clk.nextPosedge;
    capture.inject(0);
    input.inject(0);
    expect(core.occupied.value, LogicValue.one);
    expect(core.compactedLanes.validCount.value.toInt(), 2);
    expect(core.compactedLanes.lanes.arrayElements[1].value.toInt(), 0x22);

    input.lanes.arrayElements[0].inject(0x33);
    input.validMask.inject(1);
    capture.inject(1);
    releaseAction.inject(1);
    await clk.nextPosedge;
    capture.inject(0);
    releaseAction.inject(0);
    expect(core.occupied.value, LogicValue.one);
    expect(core.compactedLanes.validCount.value.toInt(), 1);
    expect(core.compactedLanes.lanes.arrayElements[0].value.toInt(), 0x33);
    await Simulator.endSimulation();
  });

  for (final laneCount in [1, 2, 4]) {
    test('neutral lane cores build nested at capacity $laneCount', () async {
      final harness = _LaneCompactorHarness(laneCount);
      await harness.build();
      expect(harness.dumpSystemVerilog(), isNotEmpty);
    });
  }
}

class _LaneCompactorHarness extends Module {
  _LaneCompactorHarness(int laneCount)
      : super(definitionName: 'LaneCompactorHarness_L$laneCount') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final capture = addInput('capture', Logic());
    final releaseAction = addInput('releaseAction', Logic());
    final masked = addTypedInput(
      'masked',
      _maskedLanes(laneCount, 'masked'),
    );
    final countWidth = widthFor(laneCount + 1);
    final combinational = LaneCompactor<Logic>(
      maskedLanes: masked,
      countWidth: countWidth,
      name: 'combinational',
    );
    final scheduled = ScheduledLaneCompactor<Logic>(
      clk: clk,
      reset: reset,
      maskedLanes: masked,
      capture: capture,
      release: releaseAction,
      countWidth: countWidth,
      name: 'scheduled',
    );

    addOutput('combinationalCount', width: countWidth) <=
        combinational.compactedLanes.validCount;
    addOutput('scheduledCount', width: countWidth) <=
        scheduled.compactedLanes.validCount;
    addOutput('occupied') <= scheduled.occupied;
  }
}
