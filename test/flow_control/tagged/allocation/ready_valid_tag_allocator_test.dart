// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_tag_allocator_test.dart
// Tests atomic payload dispatch and tag allocation.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('joins payload and allocation only on one accepted transfer', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final allocation =
        IrrevocableReadyValidInterface<Logic>(Logic(name: 'index', width: 2));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final pool = ReadyValidIndexPool(
        clk: clk,
        reset: reset,
        allocation: allocation,
        release: release,
        capacity: 3);
    final upstream =
        ValidThenReadyInterface<Logic>(Logic(name: 'payload', width: 8));
    final downstream = ReadyAndValidInterface<Tagged<Logic>>(
        Tagged(Logic(name: 'taggedPayload', width: 8), tagWidth: 2));
    final join = ReadyValidTagAllocator(
        upstream: upstream, allocation: allocation, downstream: downstream);

    await join.build();
    unawaited(Simulator.run());

    reset.inject(1);
    release.valid.inject(0);
    release.data.tag.inject(0);
    upstream.valid.inject(0);
    upstream.data.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.inject(0x5a);
    await clk.nextPosedge;
    expect(upstream.ready.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.tag.value.toInt(), 0);
    expect(downstream.data.data.value.toInt(), 0x5a);
    expect(pool.allocatedCount.value.toInt(), 0,
        reason: 'A stalled joined offer must not consume its allocation.');

    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(pool.allocatedCount.value.toInt(), 1);
    expect(downstream.data.tag.value.toInt(), 1);
    expect(downstream.data.data.value.toInt(), 0x5a);

    upstream.valid.inject(0);
    await clk.nextPosedge;
    expect(allocation.data.value.toInt(), 1,
        reason: 'An allocation must not advance without a payload.');
    expect(pool.allocatedCount.value.toInt(), 1);
    await Simulator.endSimulation();
  });
}
