// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// scheduled_counted_lane_window_test.dart
// Tests protocol-neutral scheduled counted-lane buffering.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

CompactedLanes<Logic> _countedLanes(int count, String name) =>
    CompactedLanes<Logic>(
      LogicArray([count], 8, name: '${name}_lanes'),
      countWidth: widthFor(count + 1),
      name: name,
    );

void main() {
  tearDown(Simulator.reset);

  test('writes, advances, appends, and replaces scheduled lanes', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final load = Logic();
    final write = Logic();
    final advance = Logic();
    final advanceCount = Logic(width: widthFor(4 + 1));
    final clear = Logic();
    final input = _countedLanes(4, 'input');
    final core = ScheduledCountedLaneWindow<Logic>(
      clk: clk,
      reset: reset,
      inputLanes: input,
      load: load,
      write: write,
      advance: advance,
      advanceCount: advanceCount,
      clear: clear,
    );
    await core.build();
    unawaited(Simulator.run());

    reset.inject(1);
    load.inject(0);
    write.inject(0);
    advance.inject(0);
    advanceCount.inject(1);
    clear.inject(0);
    input.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    for (var lane = 0; lane < 4; lane++) {
      input.lanes.arrayElements[lane].inject(0x10 + lane);
    }
    input.validCount.inject(4);
    write.inject(1);
    await clk.nextPosedge;
    write.inject(0);
    expect(core.bufferedCount.value.toInt(), 4);
    expect(core.window.validCount.value.toInt(), 4);

    for (var lane = 0; lane < 3; lane++) {
      input.lanes.arrayElements[lane].inject(0x20 + lane);
    }
    input.validCount.inject(3);
    advanceCount.inject(2);
    advance.inject(1);
    write.inject(1);
    await clk.nextPosedge;
    advance.inject(0);
    write.inject(0);
    expect(core.bufferedCount.value.toInt(), 5);
    expect(
      core.window.lanes.arrayElements
          .map((lane) => lane.value.toInt())
          .toList(),
      [0x12, 0x13, 0x20, 0x21],
    );

    input.lanes.arrayElements[0].inject(0xaa);
    input.validCount.inject(1);
    load.inject(1);
    await clk.nextPosedge;
    load.inject(0);
    expect(core.bufferedCount.value.toInt(), 1);
    expect(core.window.lanes.arrayElements.first.value.toInt(), 0xaa);

    input.validCount.inject(0);
    load.inject(1);
    await clk.nextPosedge;
    expect(core.invalidInputCount.value, LogicValue.one);
    expect(core.bufferedCount.value.toInt(), 0);
    load.inject(0);
    await Simulator.endSimulation();
  });

  for (final (laneCount, bufferBeats) in [(1, 1), (4, 4)]) {
    test('empty zero advance preserves L$laneCount B$bufferBeats window state',
        () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final load = Logic();
      final write = Logic();
      final advance = Logic();
      final advanceCount = Logic(width: widthFor(laneCount + 1));
      final clear = Logic();
      final input = _countedLanes(laneCount, 'input');
      final core = ScheduledCountedLaneWindow<Logic>(
        clk: clk,
        reset: reset,
        inputLanes: input,
        load: load,
        write: write,
        advance: advance,
        advanceCount: advanceCount,
        clear: clear,
        bufferBeats: bufferBeats,
      );
      await core.build();
      unawaited(Simulator.run());

      reset.inject(1);
      load.inject(0);
      write.inject(0);
      advance.inject(0);
      advanceCount.inject(0);
      clear.inject(0);
      input.inject(0);
      await clk.nextPosedge;
      reset.inject(0);

      final initialWindow =
          core.window.lanes.arrayElements.map((lane) => lane.value).toList();
      final initialBuffer =
          core.bufferedLanes.arrayElements.map((lane) => lane.value).toList();
      advance.inject(1);
      await clk.nextPosedge;
      expect(core.invalidAdvance.value, LogicValue.one);
      expect(core.bufferedCount.value.toInt(), 0);
      expect(core.window.validCount.value.toInt(), 0);
      expect(
        core.window.lanes.arrayElements.map((lane) => lane.value).toList(),
        initialWindow,
      );
      expect(
        core.bufferedLanes.arrayElements.map((lane) => lane.value).toList(),
        initialBuffer,
      );

      await clk.nextPosedge;
      expect(core.invalidAdvance.value, LogicValue.one);
      expect(core.bufferedCount.value.toInt(), 0);
      expect(core.window.validCount.value.toInt(), 0);
      advance.inject(0);
      await Simulator.endSimulation();
    });
  }

  for (final laneCount in [1, 2, 4]) {
    test('scheduled window builds nested at capacity $laneCount', () async {
      final harness = _CountedWindowHarness(laneCount);
      await harness.build();
      expect(
        harness.window.bufferedCount.width,
        widthFor((laneCount * 2) + 1),
      );
      expect(harness.dumpSystemVerilog(), isNotEmpty);
    });
  }
}

class _CountedWindowHarness extends Module {
  late final ScheduledCountedLaneWindow<Logic> window;

  _CountedWindowHarness(int laneCount)
      : super(definitionName: 'CountedWindowHarness_L$laneCount') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final load = addInput('load', Logic());
    final write = addInput('write', Logic());
    final advance = addInput('advance', Logic());
    final advanceCount = addInput(
      'advanceCount',
      Logic(width: widthFor(laneCount + 1)),
      width: widthFor(laneCount + 1),
    );
    final clear = addInput('clear', Logic());
    final input = addTypedInput(
      'inputLanes',
      _countedLanes(laneCount, 'input'),
    );
    window = ScheduledCountedLaneWindow<Logic>(
      clk: clk,
      reset: reset,
      inputLanes: input,
      load: load,
      write: write,
      advance: advance,
      advanceCount: advanceCount,
      clear: clear,
    );

    addOutput(
          'bufferedCount',
          width: widthFor((laneCount * 2) + 1),
        ) <=
        window.bufferedCount;
    addOutput('canWrite') <= window.canWrite;
  }
}
