// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// compacted_lane_retention_buffer_test.dart
// Tests for compacted lane retention buffer.
//
// 2026 October 9
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

CompactedLanes<Logic> _lanes({required int laneCount, required String name}) =>
    CompactedLanes(
      TypedLogicArray<Logic, LogicValue>(
        [laneCount],
        ({name}) => Logic(name: name ?? 'lane', width: 8),
        name: '${name}Lanes',
      ),
      countWidth: widthFor(laneCount + 1),
      name: name,
    );

class _RetentionBufferHarness extends Module {
  _RetentionBufferHarness({
    required Logic clk,
    required Logic reset,
    required Logic consumeMask,
    required ReadyValidInterface<CompactedLanes<Logic>> refill,
  }) : super(definitionName: 'RetentionBufferHarness') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    consumeMask = addInput('consumeMask', consumeMask, width: 2);
    final localRefill = addPairInterface(refill, PairRole.consumer,
        uniquify: (original) => 'refill_$original');
    CompactedLaneRetentionBuffer<Logic>(
      clk: clk,
      reset: reset,
      refill: localRefill,
      consumeMask: consumeMask,
    );
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('retains survivors in order and appends an accepted refill', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic(name: 'reset');
    final consumeMask = Logic(name: 'consumeMask', width: 2);
    final refill = ReadyAndValidInterface(_lanes(laneCount: 2, name: 'refill'));
    final dut = CompactedLaneRetentionBuffer<Logic>(
      clk: clk,
      reset: reset,
      refill: refill,
      consumeMask: consumeMask,
    );

    await dut.build();
    Simulator.setMaxSimTime(100);
    unawaited(Simulator.run());
    reset.inject(1);
    consumeMask.inject(0);
    refill.valid.inject(0);
    refill.data.validCount.inject(0);
    for (final lane in refill.data.lanes.arrayElements) {
      lane.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    refill.valid.inject(1);
    refill.data.validCount.inject(2);
    refill.data.lanes.arrayElements[0].inject(0x11);
    refill.data.lanes.arrayElements[1].inject(0x22);
    await clk.nextPosedge;
    refill.valid.inject(0);
    expect(dut.lanes.validCount.value.toInt(), equals(2));
    expect(dut.lanes.lanes.arrayElements[0].value.toInt(), equals(0x11));
    expect(dut.lanes.lanes.arrayElements[1].value.toInt(), equals(0x22));

    consumeMask.inject(0x1);
    await clk.nextPosedge;
    consumeMask.inject(0);
    expect(dut.lanes.validCount.value.toInt(), equals(1));
    expect(dut.lanes.lanes.arrayElements[0].value.toInt(), equals(0x22));

    refill.valid.inject(1);
    refill.data.validCount.inject(1);
    refill.data.lanes.arrayElements[0].inject(0x33);
    consumeMask.inject(0x1);
    await clk.nextPosedge;
    refill.valid.inject(0);
    consumeMask.inject(0);
    expect(dut.lanes.validCount.value.toInt(), equals(1));
    expect(dut.lanes.lanes.arrayElements[0].value.toInt(), equals(0x33));

    await Simulator.endSimulation();
  });

  test('builds through parent-owned ports and refill interface', () async {
    final harness = _RetentionBufferHarness(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      consumeMask: Logic(name: 'consumeMask', width: 2),
      refill: ReadyAndValidInterface(_lanes(laneCount: 2, name: 'refill')),
    );

    await harness.build();
  });
}
