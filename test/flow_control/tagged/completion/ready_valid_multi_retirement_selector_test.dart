// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_multi_retirement_selector_test.dart
// Tests buffered contiguous-prefix retirement selection.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('selects only the contiguous oldest completed prefix', () async {
    final fixture = _RetirementSelectorFixture();
    await fixture.buildAndReset();

    fixture.setHead(count: 3, tags: [1, 2, 3]);
    fixture.completionValid.inject(0x6);
    await Simulator.tick();
    expect(fixture.selector.proposedCount.value.toInt(), 0,
        reason: 'A missing oldest completion blocks younger lanes.');

    fixture.completionValid.inject(0x3);
    await Simulator.tick();
    expect(fixture.selector.proposedCount.value.toInt(), 2);
    expect(fixture.selector.proposedMask.value.toInt(), 3);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    expect(fixture.downstream.valid.value, LogicValue.one);
    expect(fixture.downstream.data.validCount.value.toInt(), 2);
    expect(fixture.downstream.data.consumedMask.value.toInt(), 3);
    expect(fixture.downstream.data.lanes.arrayElements[0].tag.value.toInt(), 1);
    expect(fixture.downstream.data.lanes.arrayElements[1].tag.value.toInt(), 2);
    expect(fixture.downstream.data.lanes.arrayElements[0].data.value.toInt(),
        0x10);
    expect(fixture.downstream.data.lanes.arrayElements[1].data.value.toInt(),
        0x20);
    await Simulator.endSimulation();
  });

  test('retains a stalled bundle and honors policy boundaries', () async {
    final fixture = _RetirementSelectorFixture();
    await fixture.buildAndReset();

    fixture.setHead(count: 3, tags: [0, 1, 2]);
    fixture.completionValid.inject(7);
    fixture.retirementAllowed.inject(5);
    await Simulator.tick();
    expect(fixture.selector.proposedCount.value.toInt(), 1,
        reason: 'A disallowed lane stops the prefix and all younger lanes.');
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    expect(fixture.downstream.valid.value, LogicValue.one);
    expect(fixture.downstream.data.validCount.value.toInt(), 1);

    fixture.setHead(count: 2, tags: [2, 3, 0]);
    fixture.completionData[0].inject(0xaa);
    fixture.retirementAllowed.inject(7);
    await Simulator.tick();
    expect(fixture.downstream.data.lanes.arrayElements[0].tag.value.toInt(), 0);
    expect(
        fixture.downstream.data.lanes.arrayElements[0].data.value.toInt(), 0x10,
        reason: 'Head and completion changes cannot alter a stalled bundle.');

    fixture.quiesce.inject(1);
    fixture.downstream.ready.inject(1);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    fixture.downstream.ready.inject(0);
    expect(fixture.downstream.valid.value, LogicValue.zero);
    expect(fixture.selector.quiesced.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    expect(fixture.downstream.valid.value, LogicValue.zero,
        reason: 'Quiesce prevents capture of the new ready prefix.');
    await Simulator.endSimulation();
  });
}

class _RetirementSelectorFixture {
  static const laneCount = 3;
  static const tagWidth = 2;

  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final quiesce = Logic();
  late final CompactedLanes<Logic> head;
  final completionValid = Logic(width: laneCount);
  final completionData = [
    for (var lane = 0; lane < laneCount; lane++)
      Logic(name: 'completion$lane', width: 8)
  ];
  final retirementAllowed = Logic(width: laneCount);
  late final ReadyAndValidInterface<CompactedLanes<Tagged<Logic>>> downstream;
  late final ReadyValidMultiRetirementSelector<Logic> selector;

  _RetirementSelectorFixture() {
    head = CompactedLanes(
        TypedLogicArray<Logic, LogicValue>(
            [laneCount], ({name}) => Logic(name: name, width: tagWidth),
            name: 'headTags'),
        countWidth: 2,
        name: 'headWindow');
    downstream = ReadyAndValidInterface(CompactedLanes(
        TypedLogicArray<Tagged<Logic>, LogicValue>(
            [laneCount],
            ({name}) => Tagged(Logic(name: 'data', width: 8),
                tagWidth: tagWidth, name: name),
            name: 'retirementLanes'),
        countWidth: 2,
        name: 'retirementBundle'));
    selector = ReadyValidMultiRetirementSelector(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        headWindow: head,
        completionValid: completionValid,
        completionData: completionData,
        retirementAllowed: retirementAllowed,
        downstream: downstream);
  }

  Future<void> buildAndReset() async {
    await selector.build();
    unawaited(Simulator.run());
    reset.inject(1);
    quiesce.inject(0);
    setHead(count: 0, tags: [0, 0, 0]);
    completionValid.inject(0);
    for (var lane = 0; lane < laneCount; lane++) {
      completionData[lane].inject((lane + 1) << 4);
    }
    retirementAllowed.inject(7);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
  }

  void setHead({required int count, required List<int> tags}) {
    head.validCount.inject(count);
    head.consumedMask.inject((1 << count) - 1);
    for (var lane = 0; lane < laneCount; lane++) {
      head.lanes.arrayElements[lane].inject(tags[lane]);
    }
  }
}
