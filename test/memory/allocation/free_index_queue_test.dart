// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// free_index_queue_test.dart
// Tests pipelined FIFO-policy free-index allocation.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

ReadyValidIndexAllocator _asIndexAllocator(
        ReadyValidIndexAllocator allocator) =>
    allocator;

void main() {
  tearDown(Simulator.reset);

  test('example: pipelines FIFO allocation from a latency-two memory',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final allocation = ReadyAndValidInterface<Logic>(Logic(width: 3));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 3));
    final allocator = ReadyValidFreeIndexQueue(
      clk: clk,
      reset: reset,
      allocation: allocation,
      release: release,
      capacity: 8,
      // Keep more responses in flight than the memory latency.
      prefetchDepth: 3,
      memoryReadLatency: 2,
      memoryFunctor: synchronousRegisterFileFunctor,
    );
    final sharedAllocator = _asIndexAllocator(allocator);
    await allocator.build();
    unawaited(Simulator.run());

    reset.put(1);
    allocation.ready.put(0);
    release.valid.put(0);
    await clk.nextPosedge;
    reset.put(0);
    for (var index = 0; index < 8; index++) {
      await clk.nextPosedge;
    }
    expect(allocator.initializing.value, LogicValue.zero);
    for (var cycle = 0; cycle < 3; cycle++) {
      await clk.nextPosedge;
    }
    expect(allocation.valid.value, LogicValue.one);
    expect(allocation.data.value.toInt(), 0);

    allocation.ready.put(1);
    for (var expected = 0; expected < 6; expected++) {
      expect(allocation.valid.value, LogicValue.one);
      expect(allocation.data.value.toInt(), expected);
      await clk.nextPosedge;
    }
    allocation.ready.put(0);
    expect(allocator.availableCount.value.toInt(), 2);
    expect(sharedAllocator.exhausted.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('returns a same-cycle release after remaining queued indices', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final allocation = ReadyAndValidInterface<Logic>(Logic(width: 2));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final allocator = ReadyValidFreeIndexQueue(
      clk: clk,
      reset: reset,
      allocation: allocation,
      release: release,
      capacity: 4,
      prefetchDepth: 2,
      memoryFunctor: synchronousRegisterFileFunctor,
    );
    final sharedAllocator = _asIndexAllocator(allocator);
    await allocator.build();
    unawaited(Simulator.run());

    reset.put(1);
    allocation.ready.put(0);
    release.valid.put(0);
    await clk.nextPosedge;
    reset.put(0);
    for (var index = 0; index < 4; index++) {
      await clk.nextPosedge;
    }
    for (var cycle = 0; cycle < 2; cycle++) {
      await clk.nextPosedge;
    }
    expect(allocation.data.value.toInt(), 0);

    allocation.ready.put(1);
    release
      ..valid.put(1)
      ..data.tag.put(0);
    await clk.nextPosedge;
    release.valid.put(0);
    for (final expected in [1, 2, 3, 0]) {
      expect(allocation.valid.value, LogicValue.one);
      expect(allocation.data.value.toInt(), expected);
      await clk.nextPosedge;
    }
    expect(allocator.availableCount.value.toInt(), 0);
    expect(sharedAllocator.exhausted.value, LogicValue.one);
    await Simulator.endSimulation();
  });
}
