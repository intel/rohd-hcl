// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_multi_tagged_completion_table_test.dart
// Tests multiport single-beat completion storage.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('writes and looks up independent completion lanes', () async {
    final fixture = _CompletionTableFixture();
    await fixture.buildAndReset();
    expect(fixture.table, isA<ReadyValidMultiTaggedCompletionTable<Logic>>());
    expect(fixture.table.dumpSystemVerilog(),
        contains('module ReadyValidMultiTaggedCompletionTable_'));

    fixture
      ..write(0, tag: 1, data: 0x11)
      ..write(1, tag: 3, data: 0x33);
    await Simulator.tick();
    expect(fixture.writes[0].ready.value, LogicValue.one);
    expect(fixture.writes[1].ready.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    fixture.clearWrites();
    fixture.lookupTags[0].inject(3);
    fixture.lookupTags[1].inject(1);
    await fixture.clk.nextNegedge;

    expect(fixture.table.occupiedTags.value.toInt(), 0x0a);
    expect(fixture.table.lookupValid.value.toInt(), 3);
    expect(fixture.table.lookupData[0].value.toInt(), 0x33);
    expect(fixture.table.lookupData[1].value.toInt(), 0x11);
    expect(fixture.table.occupancy.value.toInt(), 2);
    await Simulator.endSimulation();
  });

  test('applies release writes and cancellation in defined order', () async {
    final fixture = _CompletionTableFixture();
    await fixture.buildAndReset();

    fixture.write(0, tag: 1, data: 0x10);
    await fixture.clk.nextPosedge;
    fixture.clearWrites();
    fixture.releaseMask
      ..valid.inject(1)
      ..data.inject(0x02);
    fixture
      ..write(0, tag: 1, data: 0x20)
      ..write(1, tag: 1, data: 0x30);
    await Simulator.tick();
    expect(fixture.table.duplicateWrites.value.toInt(), 2,
        reason: 'The later lane observes the earlier same-cycle write.');
    expect(fixture.table.occupiedTagsAfterUpdates.value.toInt(), 0x02,
        reason: 'Writes occur after release and retain the replacement.');
    await fixture.clk.nextPosedge;
    fixture.clearWrites();
    fixture.releaseMask.valid.inject(0);
    fixture.lookupTags[0].inject(1);
    await fixture.clk.nextNegedge;
    expect(fixture.table.lookupData[0].value.toInt(), 0x30,
        reason: 'The later write lane wins a same-tag data collision.');

    fixture.write(0, tag: 2, data: 0x44);
    fixture.cancellationMask
      ..valid.inject(1)
      ..data.inject(0x04);
    await Simulator.tick();
    expect(fixture.table.occupiedTagsAfterUpdates.value.toInt(), 0x02,
        reason: 'Cancellation drops a same-cycle completion write.');
    await fixture.clk.nextPosedge;
    fixture.clearWrites();
    fixture.cancellationMask.valid.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.table.occupiedTags.value.toInt(), 0x02);
    await Simulator.endSimulation();
  });

  test('reports invalid writes and unoccupied mask operations', () async {
    final fixture = _CompletionTableFixture(capacity: 3);
    await fixture.buildAndReset();

    fixture.write(1, tag: 3, data: 0x55);
    fixture.releaseMask
      ..valid.inject(1)
      ..data.inject(0x01);
    fixture.cancellationMask
      ..valid.inject(1)
      ..data.inject(0x04);
    fixture.lookupTags[0].inject(3);
    await Simulator.tick();

    expect(fixture.table.invalidWrites.value.toInt(), 2);
    expect(fixture.table.releaseUnoccupiedMask.value.toInt(), 1);
    expect(fixture.table.cancelUnoccupiedMask.value.toInt(), 4);
    expect(fixture.table.invalidLookups.value[0], LogicValue.one);
    await Simulator.endSimulation();
  });
}

class _CompletionTableFixture {
  final int capacity;
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  late final List<ValidThenReadyInterface<Tagged<Logic>>> writes;
  late final ReadyAndValidInterface<Logic> releaseMask;
  late final ReadyAndValidInterface<Logic> cancellationMask;
  late final List<Logic> lookupTags;
  late final MultiTaggedCompletionTable<Logic> table;

  _CompletionTableFixture(
      {this.capacity = 4,
      MultiTaggedCompletionTableFunctor<Logic>? implementation}) {
    final tagWidth = max(1, capacity.log2Ceil);
    writes = [
      for (var lane = 0; lane < 2; lane++)
        ValidThenReadyInterface(Tagged(
            Logic(name: 'completionData$lane', width: 8),
            tagWidth: tagWidth,
            name: 'completion$lane'))
    ];
    releaseMask =
        ReadyAndValidInterface(Logic(name: 'releaseMask', width: capacity));
    cancellationMask = ReadyAndValidInterface(
        Logic(name: 'cancellationMask', width: capacity));
    lookupTags = [
      for (var port = 0; port < 2; port++)
        Logic(name: 'lookupTag$port', width: tagWidth)
    ];
    table = (implementation ??
            readyValidMultiTaggedCompletionTableFunctor<Logic>())(
        clk: clk,
        reset: reset,
        writes: writes,
        releaseMask: releaseMask,
        cancellationMask: cancellationMask,
        lookupTags: lookupTags,
        capacity: capacity,
        name: 'completion_table');
  }

  Future<void> buildAndReset() async {
    await table.build();
    unawaited(Simulator.run());
    reset.inject(1);
    clearWrites();
    releaseMask.valid.inject(0);
    releaseMask.data.inject(0);
    cancellationMask.valid.inject(0);
    cancellationMask.data.inject(0);
    for (final tag in lookupTags) {
      tag.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);
  }

  void write(int lane, {required int tag, required int data}) {
    writes[lane]
      ..valid.inject(1)
      ..data.tag.inject(tag)
      ..data.data.inject(data);
  }

  void clearWrites() {
    for (final write in writes) {
      write
        ..valid.inject(0)
        ..data.tag.inject(0)
        ..data.data.inject(0);
    }
  }
}
