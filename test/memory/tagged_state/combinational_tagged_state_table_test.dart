// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// combinational_tagged_state_table_test.dart
// Tests direct-index tagged state allocation, lookup, and release.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _PairPayload extends LogicStructure {
  late final Logic first;
  late final Logic second;

  _PairPayload({String name = 'pairPayload'})
      : super([
          Logic(name: 'first', width: 4),
          Logic(name: 'second', width: 4),
        ], name: name) {
    first = elements[0];
    second = elements[1];
  }

  _PairPayload._clone(super.elements, {required super.name}) {
    first = elements[0];
    second = elements[1];
  }

  @override
  _PairPayload clone({String? name}) =>
      _PairPayload._clone(elements.map((element) => element.clone()),
          name: name ?? this.name);
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('writes, overwrites, looks up, and releases direct-index state',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final write = ReadyAndValidInterface<Tagged<Logic>>(
        Tagged(Logic(name: 'data', width: 8), tagWidth: 2));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final lookupTag = Logic(width: 2);
    final table = CombinationalTaggedStateTable(
        clk: clk,
        reset: reset,
        write: write,
        release: release,
        lookupTag: lookupTag,
        capacity: 3);
    await table.build();
    unawaited(Simulator.run());

    reset.inject(1);
    write.valid.inject(0);
    release.valid.inject(0);
    lookupTag.inject(1);
    await clk.nextPosedge;
    reset.inject(0);

    write.valid.inject(1);
    write.data.tag.inject(1);
    write.data.data.inject(0x55);
    await clk.nextPosedge;
    write.valid.inject(0);
    await clk.nextNegedge;
    expect(table.lookupValid.value, LogicValue.one);
    expect(table.lookupData.value.toInt(), 0x55);
    expect(table.allocatedCount.value.toInt(), 1);

    write.valid.inject(1);
    write.data.data.inject(0xaa);
    await clk.nextPosedge;
    write.valid.inject(0);
    expect(table.overwrite.previousValue, LogicValue.one);
    await clk.nextNegedge;
    expect(table.lookupData.value.toInt(), 0xaa);

    release.valid.inject(1);
    release.data.tag.inject(1);
    await clk.nextPosedge;
    release.valid.inject(0);
    await clk.nextNegedge;
    expect(table.lookupValid.value, LogicValue.zero);
    expect(table.empty.value, LogicValue.one);

    release.valid.inject(1);
    await clk.nextPosedge;
    release.data.tag.inject(3);
    await clk.nextPosedge;
    release.valid.inject(0);
    expect(table.doubleRelease.previousValue, LogicValue.zero);
    expect(table.invalidRelease.previousValue, LogicValue.one);
    lookupTag.inject(3);
    await clk.nextNegedge;
    expect(table.invalidLookup.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  for (final policy in TaggedStateCollisionPolicy.values) {
    test('${policy.name} resolves same-tag write and release', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final write = ReadyAndValidInterface<Tagged<Logic>>(
          Tagged(Logic(name: 'data', width: 8), tagWidth: 1));
      final release =
          ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 1));
      final lookupTag = Logic();
      final table = CombinationalTaggedStateTable(
          clk: clk,
          reset: reset,
          write: write,
          release: release,
          lookupTag: lookupTag,
          capacity: 2,
          collisionPolicy: policy);
      await table.build();
      unawaited(Simulator.run());

      reset.inject(1);
      write.valid.inject(0);
      release.valid.inject(0);
      lookupTag.inject(0);
      await clk.nextPosedge;
      reset.inject(0);
      write.valid.inject(1);
      write.data.tag.inject(0);
      write.data.data.inject(1);
      await clk.nextPosedge;

      release.valid.inject(1);
      release.data.tag.inject(0);
      write.data.data.inject(2);
      await clk.nextPosedge;
      write.valid.inject(0);
      release.valid.inject(0);
      expect(table.writeReleaseCollision.previousValue, LogicValue.one);
      await clk.nextNegedge;
      expect(
          table.lookupValid.value,
          policy == TaggedStateCollisionPolicy.writeWins
              ? LogicValue.one
              : LogicValue.zero);
      if (policy == TaggedStateCollisionPolicy.writeWins) {
        expect(table.lookupData.value.toInt(), 2);
      }
      await Simulator.endSimulation();
    });
  }

  test('stores and returns a typed LogicStructure payload', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final write = ReadyAndValidInterface<Tagged<_PairPayload>>(
        Tagged(_PairPayload(), tagWidth: 1));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 1));
    final lookupTag = Logic();
    final table = CombinationalTaggedStateTable<_PairPayload>(
        clk: clk,
        reset: reset,
        write: write,
        release: release,
        lookupTag: lookupTag,
        capacity: 2);
    await table.build();
    unawaited(Simulator.run());

    reset.inject(1);
    write.valid.inject(0);
    release.valid.inject(0);
    lookupTag.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    write.valid.inject(1);
    write.data.tag.inject(0);
    write.data.data.first.inject(3);
    write.data.data.second.inject(12);
    await clk.nextPosedge;
    write.valid.inject(0);
    await clk.nextNegedge;
    expect(table.lookupValid.value, LogicValue.one);
    expect(table.lookupData.first.value.toInt(), 3);
    expect(table.lookupData.second.value.toInt(), 12);
    await Simulator.endSimulation();
  });
}
