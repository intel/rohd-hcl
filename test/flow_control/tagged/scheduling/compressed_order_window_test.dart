// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// compressed_order_window_test.dart
// Tests for Compressed Order Window.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('retires only complete, non-faulting compressed groups', () async {
    final fixture = _CompressedFixture();
    await fixture.buildAndReset();

    fixture
      ..setHead(count: 3, tags: [1, 2, 3])
      ..setEntry(0, uops: 2, completed: 3, metadata: 0x11)
      ..setEntry(1, uops: 3, completed: 3, metadata: 0x22)
      ..setEntry(2, uops: 1, completed: 1, metadata: 0x33);
    await Simulator.tick();
    expect(fixture.selector.selector.proposedCount.value.toInt(), 1,
        reason: 'The incomplete second group blocks younger groups.');

    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    expect(fixture.downstream.valid.value, LogicValue.one);
    expect(fixture.downstream.data.validCount.value.toInt(), 1);
    expect(
        fixture.downstream.data.lanes.arrayElements[0].data.metadata.value
            .toInt(),
        0x11);

    fixture.downstream.ready.inject(1);
    await fixture.clk.nextPosedge;
    fixture.downstream.ready.inject(0);
    fixture
      ..setEntry(1, uops: 3, completed: 7, exception: 1, metadata: 0x22)
      ..setEntry(2, uops: 1, completed: 1, metadata: 0x33);
    await Simulator.tick();
    expect(fixture.selector.selector.proposedCount.value.toInt(), 1,
        reason: 'An exception stops the prefix at the faulting group.');
    await Simulator.endSimulation();
  });
}

class _CompressedFixture {
  static const laneCount = 3;
  static const maxUops = 3;
  static const tagWidth = 3;

  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final quiesce = Logic();
  late final CompactedLanes<Logic> head;
  late final List<CompressedOrderEntry<Logic>> entries;
  late final ReadyAndValidInterface<
      CompactedLanes<Tagged<CompressedOrderEntry<Logic>>>> downstream;
  late final ReadyValidCompressedRetirementSelector<Logic,
      CompressedOrderEntry<Logic>> selector;

  _CompressedFixture() {
    head = CompactedLanes(
        TypedLogicArray<Logic, LogicValue>(
            [laneCount], ({name}) => Logic(name: name, width: tagWidth),
            name: 'headTags'),
        countWidth: 2,
        name: 'headWindow');
    entries = [
      for (var lane = 0; lane < laneCount; lane++)
        CompressedOrderEntry<Logic>(
            metadata: Logic(name: 'metadata', width: 8),
            maxUops: maxUops,
            uopCountWidth: 2,
            realDestCountWidth: 2,
            name: 'entry$lane')
    ];
    downstream = ReadyAndValidInterface(CompactedLanes(
        TypedLogicArray<Tagged<CompressedOrderEntry<Logic>>, LogicValue>(
            [laneCount],
            ({name}) => Tagged(entries[0].clone(name: 'data'),
                tagWidth: tagWidth, name: name),
            name: 'retirementLanes'),
        countWidth: 2,
        name: 'retirementBundle'));
    selector = ReadyValidCompressedRetirementSelector(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        headWindow: head,
        entries: entries,
        downstream: downstream);
  }

  Future<void> buildAndReset() async {
    await selector.build();
    unawaited(Simulator.run());
    reset.inject(1);
    quiesce.inject(0);
    setHead(count: 0, tags: [0, 0, 0]);
    for (var lane = 0; lane < laneCount; lane++) {
      setEntry(lane, uops: 0, completed: 0, metadata: 0);
    }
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

  void setEntry(int lane,
      {required int uops,
      required int completed,
      required int metadata,
      int exception = 0,
      int flush = 0}) {
    final entry = entries[lane];
    entry.uopCount.inject(uops);
    entry.completedMask.inject(completed);
    entry.exceptionMask.inject(exception);
    entry.flushMask.inject(flush);
    entry.realDestCount.inject(0);
    entry.metadata.inject(metadata);
  }
}
