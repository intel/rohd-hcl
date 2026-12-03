// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// scheduled_framed_lane_aligner_test.dart
// Tests protocol-neutral scheduled framed lane alignment.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

Frame<CompactedLanes<Logic>> _inputFrame(int count, String name) =>
    Frame<CompactedLanes<Logic>>(
      CompactedLanes<Logic>(
        LogicArray([count], 8, name: '${name}_lanes'),
        countWidth: widthFor(count + 1),
        name: '${name}_counted',
      ),
      name: name,
    );

void main() {
  tearDown(Simulator.reset);

  test('rotates, offsets, retains, and advances a scheduled frame', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final start = Logic();
    final write = Logic();
    final advance = Logic();
    final inputOffset = Logic(width: widthFor(4));
    final outputOffset = Logic(width: widthFor(4));
    final advanceCount = Logic(width: widthFor(4 + 1));
    final input = _inputFrame(4, 'input');
    final core = ScheduledFramedLaneAligner<Logic>(
      clk: clk,
      reset: reset,
      inputFrame: input,
      start: start,
      write: write,
      advance: advance,
      inputOffset: inputOffset,
      outputOffset: outputOffset,
      advanceCount: advanceCount,
    );
    await core.build();
    unawaited(Simulator.run());

    reset.inject(1);
    start.inject(0);
    write.inject(0);
    advance.inject(0);
    inputOffset.inject(0);
    outputOffset.inject(0);
    advanceCount.inject(1);
    input.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    for (var lane = 0; lane < 4; lane++) {
      input.data.lanes.arrayElements[lane].inject(0x10 + lane);
    }
    input.data.validCount.inject(3);
    input.last.inject(1);
    inputOffset.inject(2);
    outputOffset.inject(1);
    advanceCount.inject(2);
    start.inject(1);
    write.inject(1);
    await clk.nextPosedge;
    start.inject(0);
    write.inject(0);
    await clk.nextPosedge;

    expect(core.presenting.value, LogicValue.one);
    expect(core.alignedFrame.data.validMask.value.toInt(), 0x6);
    expect(core.alignedFrame.data.lanes.arrayElements[1].value.toInt(), 0x12);
    expect(core.alignedFrame.data.lanes.arrayElements[2].value.toInt(), 0x13);
    expect(core.alignedFrame.last.value, LogicValue.zero);

    advanceCount.inject(1);
    await clk.nextPosedge;
    expect(core.alignedFrame.data.validMask.value.toInt(), 0x6);
    expect(core.alignedFrame.data.lanes.arrayElements[1].value.toInt(), 0x12);

    advance.inject(1);
    await clk.nextPosedge;
    advance.inject(0);
    expect(core.presenting.value, LogicValue.one);
    expect(core.alignedFrame.data.validMask.value.toInt(), 1);
    expect(
        core.alignedFrame.data.lanes.arrayElements.first.value.toInt(), 0x10);
    expect(core.alignedFrame.last.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  for (final laneCount in [1, 2, 4]) {
    test('scheduled aligner builds nested at capacity $laneCount', () async {
      final harness = _FramedAlignerHarness(laneCount);
      await harness.build();
      expect(
        harness.aligner.bufferedCount.width,
        widthFor((laneCount * 2) + 1),
      );
      expect(harness.dumpSystemVerilog(), isNotEmpty);
    });
  }
}

class _FramedAlignerHarness extends Module {
  late final ScheduledFramedLaneAligner<Logic> aligner;

  _FramedAlignerHarness(int laneCount)
      : super(definitionName: 'FramedAlignerHarness_L$laneCount') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final start = addInput('start', Logic());
    final write = addInput('write', Logic());
    final advance = addInput('advance', Logic());
    final inputOffset = addInput(
      'inputOffset',
      Logic(width: widthFor(laneCount)),
      width: widthFor(laneCount),
    );
    final outputOffset = addInput(
      'outputOffset',
      Logic(width: widthFor(laneCount)),
      width: widthFor(laneCount),
    );
    final advanceCount = addInput(
      'advanceCount',
      Logic(width: widthFor(laneCount + 1)),
      width: widthFor(laneCount + 1),
    );
    final input = addTypedInput(
      'inputFrame',
      _inputFrame(laneCount, 'input'),
    );
    aligner = ScheduledFramedLaneAligner<Logic>(
      clk: clk,
      reset: reset,
      inputFrame: input,
      start: start,
      write: write,
      advance: advance,
      inputOffset: inputOffset,
      outputOffset: outputOffset,
      advanceCount: advanceCount,
    );

    addOutput('presenting') <= aligner.presenting;
    addOutput('mask', width: laneCount) <= aligner.alignedFrame.data.validMask;
  }
}
