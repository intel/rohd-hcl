// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_index_allocator_test.dart
// Tests linked-list free-index allocation with synchronous storage.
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

  test('allocates initialized indices through a prefetched head', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final allocation = ReadyAndValidInterface<Logic>(Logic(width: 2));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final allocator = ReadyValidMemoryIndexAllocator(
      clk: clk,
      reset: reset,
      allocation: allocation,
      release: release,
      capacity: 4,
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
    expect(allocator.initializing.value, LogicValue.zero);
    expect(allocation.valid.value, LogicValue.one);
    expect(allocation.data.value.toInt(), 0);
    expect(sharedAllocator.exhausted.value, LogicValue.zero);

    allocation.ready.put(1);
    await clk.nextPosedge;
    allocation.ready.put(0);
    await clk.nextPosedge;
    expect(allocation.valid.value, LogicValue.one);
    expect(allocation.data.value.toInt(), 1);
    expect(allocator.availableCount.value.toInt(), 3);
    await Simulator.endSimulation();
  });

  for (final kind in ['linked list', 'FIFO ring']) {
    test('$kind core allocates and releases through action offers', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final allocate = Logic();
      final release = Logic();
      final releaseIndex = Logic(width: 2);
      IndexAllocator create() => kind == 'linked list'
          ? MemoryIndexAllocator(
              clk: clk,
              reset: reset,
              allocate: allocate,
              release: release,
              releaseIndex: releaseIndex,
              capacity: 4,
            )
          : FreeIndexQueue(
              clk: clk,
              reset: reset,
              allocate: allocate,
              release: release,
              releaseIndex: releaseIndex,
              capacity: 4,
              prefetchDepth: 2,
            );
      final core = create();
      await (core as Module).build();
      unawaited(Simulator.run());

      reset.put(1);
      allocate.put(0);
      release.put(0);
      releaseIndex.put(0);
      await clk.nextPosedge;
      reset.put(0);
      while (core.initializing.value.toBool() ||
          !core.canAllocate.value.toBool()) {
        await clk.nextPosedge;
      }
      expect(core.allocatedIndex.value.toInt(), 0);
      expect(core.allocateAccepted.value, LogicValue.zero);
      expect(core.canRelease.value, LogicValue.zero);

      allocate.put(1);
      expect(core.allocateAccepted.value, LogicValue.one);
      expect(core.canRelease.value, LogicValue.one);
      await clk.nextPosedge;
      allocate.put(0);
      release.put(1);
      releaseIndex.put(0);
      expect(core.releaseAccepted.value, LogicValue.one);
      await clk.nextPosedge;
      release.put(0);
      await clk.nextPosedge;
      expect(core.availableCount.value.toInt(), 4);
      expect(core.exhausted.value, LogicValue.zero);
      await Simulator.endSimulation();
    });
  }
}
