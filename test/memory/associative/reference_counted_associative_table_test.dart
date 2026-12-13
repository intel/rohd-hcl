// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reference_counted_associative_table_test.dart
// Tests reference-counted associative allocation and reclamation.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('acquisition and lookup must use compatible tag schemas', () {
    ReferenceCountedAssociativeTable create(Logic acquire, Logic lookup) =>
        ReferenceCountedAssociativeTable(
          clk: Logic(),
          reset: Logic(),
          acquireEnable: Logic(),
          acquireTag: acquire,
          releaseEnable: Logic(),
          releaseIndex: Logic(),
          lookupTag: lookup,
          capacity: 2,
          maximumReferences: 2,
        );
    Logic key(String field) => LogicStructure([Logic(name: field, width: 8)]);
    expect(() => create(key('index'), key('address')), throwsArgumentError);
    expect(() => create(key('index'), Logic(width: 8)), returnsNormally);
  });

  test('acquires, counts, releases, and reclaims an associative entry',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final acquireEnable = Logic();
    final acquireTag = Logic(width: 8);
    final releaseEnable = Logic();
    final releaseIndex = Logic(width: 2);
    final lookupTag = Logic(width: 8);
    final table = ReferenceCountedAssociativeTable(
        clk: clk,
        reset: reset,
        acquireEnable: acquireEnable,
        acquireTag: acquireTag,
        releaseEnable: releaseEnable,
        releaseIndex: releaseIndex,
        lookupTag: lookupTag,
        capacity: 3,
        maximumReferences: 3);
    await table.build();
    unawaited(Simulator.run());

    reset.inject(1);
    acquireEnable.inject(0);
    releaseEnable.inject(0);
    acquireTag.inject(0);
    releaseIndex.inject(0);
    lookupTag.inject(0x5a);
    await clk.nextPosedge;
    reset.inject(0);
    expect(table.empty.value, LogicValue.one);
    expect(table.lookupHit.value, LogicValue.zero);

    acquireEnable.inject(1);
    acquireTag.inject(0x5a);
    await clk.nextPosedge;
    acquireEnable.inject(0);
    expect(table.acquireAccepted.previousValue, LogicValue.one);
    expect(table.acquireExisting.previousValue, LogicValue.zero);
    expect(table.acquireIndex.previousValue!.toInt(), 0);
    expect(table.lookupHit.value, LogicValue.one);
    expect(table.lookupIndex.value.toInt(), 0);
    expect(table.lookupReferenceCount.value.toInt(), 1);
    expect(table.allocatedTags.value.toInt(), 0x1);

    acquireEnable.inject(1);
    await clk.nextPosedge;
    acquireEnable.inject(0);
    expect(table.acquireExisting.previousValue, LogicValue.one);
    expect(table.lookupReferenceCount.value.toInt(), 2);

    releaseEnable.inject(1);
    releaseIndex.inject(0);
    await clk.nextPosedge;
    releaseEnable.inject(0);
    expect(table.releaseAccepted.previousValue, LogicValue.one);
    expect(table.reclaimed.previousValue, LogicValue.zero);
    expect(table.lookupReferenceCount.value.toInt(), 1);

    releaseEnable.inject(1);
    await clk.nextPosedge;
    releaseEnable.inject(0);
    expect(table.reclaimed.previousValue, LogicValue.one);
    expect(table.lookupHit.value, LogicValue.zero);
    expect(table.empty.value, LogicValue.one);
    expect(table.allocatedTags.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('reports reference overflow, invalid release, and conflicting commands',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final acquireEnable = Logic();
    final acquireTag = Logic(width: 8);
    final releaseEnable = Logic();
    final releaseIndex = Logic();
    final lookupTag = Logic(width: 8);
    final table = ReferenceCountedAssociativeTable(
        clk: clk,
        reset: reset,
        acquireEnable: acquireEnable,
        acquireTag: acquireTag,
        releaseEnable: releaseEnable,
        releaseIndex: releaseIndex,
        lookupTag: lookupTag,
        capacity: 2,
        maximumReferences: 2);
    await table.build();
    unawaited(Simulator.run());

    reset.inject(1);
    acquireEnable.inject(0);
    releaseEnable.inject(0);
    acquireTag.inject(0x1a);
    releaseIndex.inject(0);
    lookupTag.inject(0x1a);
    await clk.nextPosedge;
    reset.inject(0);

    for (var count = 0; count < 2; count++) {
      acquireEnable.inject(1);
      await clk.nextPosedge;
    }
    acquireEnable.inject(0);
    expect(table.lookupReferenceCount.value.toInt(), 2);

    acquireEnable.inject(1);
    await clk.nextPosedge;
    acquireEnable.inject(0);
    expect(table.referenceOverflow.previousValue, LogicValue.one);
    expect(table.lookupReferenceCount.value.toInt(), 2);

    releaseEnable.inject(1);
    releaseIndex.inject(1);
    await clk.nextPosedge;
    releaseEnable.inject(0);
    expect(table.invalidRelease.previousValue, LogicValue.one);

    acquireEnable.inject(1);
    releaseEnable.inject(1);
    await clk.nextPosedge;
    acquireEnable.inject(0);
    releaseEnable.inject(0);
    expect(table.operationConflict.previousValue, LogicValue.one);
    expect(table.lookupReferenceCount.value.toInt(), 2);
    await Simulator.endSimulation();
  });
}
