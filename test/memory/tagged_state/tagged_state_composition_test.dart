// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_state_composition_test.dart
// Tests atomic composition of tagged state and allocation lifecycle events.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('one tagged release atomically updates state and its allocator',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final allocation = IrrevocableReadyValidInterface<Logic>(Logic(width: 2));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final allocatorRelease =
        ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final tableRelease =
        ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final write = ReadyAndValidInterface<Tagged<Logic>>(
        Tagged(Logic(name: 'state', width: 8), tagWidth: 2));
    final lookupTag = Logic(width: 2);
    final allocator = ReadyValidIndexPool(
      clk: clk,
      reset: reset,
      allocation: allocation,
      release: allocatorRelease,
      capacity: 4,
    );
    final table = CombinationalTaggedStateTable(
      clk: clk,
      reset: reset,
      write: write,
      release: tableRelease,
      lookupTag: lookupTag,
      capacity: 4,
    );
    final fork = ReadyValidBroadcastFork<TagRelease>(
      upstream: release,
      downstreams: [allocatorRelease, tableRelease],
    );
    await allocator.build();
    await table.build();
    await fork.build();
    unawaited(Simulator.run());

    reset.inject(1);
    allocation.ready.inject(1);
    release.valid.inject(0);
    write.valid.inject(0);
    lookupTag.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    expect(allocation.data.value.toInt(), 0);
    write.data.tag.inject(0);
    write.data.data.inject(0x5a);
    write.valid.inject(1);
    await clk.nextPosedge;
    write.valid.inject(0);
    allocation.ready.inject(0);
    await clk.nextNegedge;
    expect(allocator.availableCount.value.toInt(), 3);
    expect(table.lookupValid.value, LogicValue.one);

    release.data.tag.inject(0);
    release.valid.inject(1);
    await clk.nextPosedge;
    release.valid.inject(0);
    await clk.nextNegedge;
    expect(allocator.availableCount.value.toInt(), 4);
    expect(table.lookupValid.value, LogicValue.zero);
    expect(allocator.doubleRelease.value, LogicValue.zero);
    expect(table.doubleRelease.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('a broadcast release waits until every state owner is ready', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 1));
    final tableRelease =
        ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 1));
    final delayedOwner =
        ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 1));
    final write = ReadyAndValidInterface<Tagged<Logic>>(
        Tagged(Logic(name: 'state', width: 8), tagWidth: 1));
    final lookupTag = Logic();
    final table = CombinationalTaggedStateTable(
      clk: clk,
      reset: reset,
      write: write,
      release: tableRelease,
      lookupTag: lookupTag,
      capacity: 2,
    );
    final fork = ReadyValidBroadcastFork<TagRelease>(
      upstream: release,
      downstreams: [tableRelease, delayedOwner],
    );
    await table.build();
    await fork.build();
    unawaited(Simulator.run());

    reset.inject(1);
    write.valid.inject(0);
    release.valid.inject(0);
    delayedOwner.ready.inject(0);
    lookupTag.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    write.data.tag.inject(0);
    write.data.data.inject(0x33);
    write.valid.inject(1);
    await clk.nextPosedge;
    write.valid.inject(0);

    release.data.tag.inject(0);
    release.valid.inject(1);
    await clk.nextPosedge;
    expect(release.ready.previousValue, LogicValue.zero);
    expect(table.lookupValid.value, LogicValue.one,
        reason: 'no release consumer may advance independently');

    delayedOwner.ready.inject(1);
    await clk.nextPosedge;
    release.valid.inject(0);
    await clk.nextNegedge;
    expect(table.lookupValid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });
}
