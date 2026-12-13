// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_prefetched_index_pool_test.dart
// Tests restorable prefetched free-index storage bindings.
//
// 2026 August 31
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('prefetches flop-backed indices and stages multiple releases', () async {
    final fixture =
        _PrefetchedPoolFixture(capacity: 4, initiallyAvailableIndices: [2, 3]);
    await fixture.buildAndReset();
    await fixture.waitForRebuild();

    expect(await fixture.acceptAllocation(), 2);
    expect(await fixture.acceptAllocation(), 3);
    expect(fixture.pool.exhausted.value, LogicValue.one);

    fixture.releases[0]
      ..valid.inject(1)
      ..data.tag.inject(2);
    fixture.releases[1]
      ..valid.inject(1)
      ..data.tag.inject(3);
    await Simulator.tick();
    expect(fixture.releases[0].ready.value, LogicValue.one);
    expect(fixture.releases[1].ready.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    fixture.clearReleases();
    expect(fixture.pool.availableCount.value.toInt(), 2);

    expect(await fixture.acceptAllocation(), 2);
    expect(await fixture.acceptAllocation(), 3);
    expect(fixture.pool.bufferedReleaseCount.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('flushes prefetch state and rebuilds from a restored snapshot',
      () async {
    final fixture = _PrefetchedPoolFixture(capacity: 4);
    await fixture.buildAndReset();
    await fixture.waitForRebuild();

    fixture.quiesce.inject(1);
    fixture.allocation.ready.inject(1);
    await fixture.waitForQuiesce();
    fixture.restore
      ..valid.inject(1)
      ..data.inject(0x0a);
    await Simulator.tick();
    expect(fixture.restore.ready.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    fixture.restore.valid.inject(0);
    fixture.allocation.ready.inject(0);
    expect(fixture.pool.rebuilding.value, LogicValue.one);
    expect(fixture.pool.allocatedMask.value.toInt(), 0x0a);

    fixture.quiesce.inject(0);
    await fixture.waitForRebuild();
    expect(await fixture.acceptAllocation(), 0);
    expect(await fixture.acceptAllocation(), 2);
    expect(fixture.pool.exhausted.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('emits an external SRAM per prefetched free-index ring', () async {
    final allocation = ReadyAndValidInterface(Logic(width: 4));
    final releases = [
      ReadyAndValidInterface(TagRelease(tagWidth: 4)),
      ReadyAndValidInterface(TagRelease(tagWidth: 4))
    ];
    final restore = ReadyAndValidInterface(Logic(width: 16));
    final pool = ReadyValidPrefetchedIndexPool(
        clk: Logic(name: 'clk'),
        reset: Logic(name: 'reset'),
        quiesce: Logic(name: 'quiesce'),
        allocations: [allocation],
        releases: releases,
        restore: restore,
        capacity: 16,
        memoryFunctor: externalSynchronousRamFunctor(
            definitionName: 'target_free_index_sram_1r1w',
            supportedReadUnderWrite: const {
              SynchronousRamReadUnderWrite.readFirst
            }),
        memoryReadLatency: 2,
        prefetchDepth: 3);
    await pool.build();

    final systemVerilog = pool.dumpSystemVerilog();
    expect(systemVerilog, contains('target_free_index_sram_1r1w #('));
    expect(systemVerilog, contains('.DEPTH(16)'));
    expect(systemVerilog, contains('.WIDTH(4)'));
    expect(systemVerilog, contains('.READ_LATENCY(2)'));
    expect(systemVerilog, contains('.READ_UNDER_WRITE("READ_FIRST")'));
    expect(
        RegExp(r'module\s+target_free_index_sram_1r1w').hasMatch(systemVerilog),
        isFalse);
  });

  test('derives custom bank storage identity from its implementation',
      () async {
    final allocation = ReadyAndValidInterface(Logic());
    final release = ReadyAndValidInterface(TagRelease(tagWidth: 1));
    final restore = ReadyAndValidInterface(Logic(width: 2));
    final pool = ReadyValidPrefetchedIndexPool(
        clk: Logic(),
        reset: Logic(),
        quiesce: Logic(),
        allocations: [allocation],
        releases: [release],
        restore: restore,
        capacity: 2,
        memoryFunctor: externalSynchronousRamFunctor(
            definitionName: 'target_free_index_sram_1r1w',
            supportedReadUnderWrite: const {
              SynchronousRamReadUnderWrite.readFirst
            }));
    await pool.build();

    expect(pool.definitionName, contains('_Starget_free_index_sram_1r1w'));
    expect(pool.memoryBinding.identity, 'target_free_index_sram_1r1w');
  });

  test('selects free-index storage from memory configuration', () async {
    final pool = ReadyValidPrefetchedIndexPool(
        clk: Logic(),
        reset: Logic(),
        quiesce: Logic(),
        allocations: [ReadyAndValidInterface(Logic(width: 2))],
        releases: [ReadyAndValidInterface(TagRelease(tagWidth: 2))],
        restore: ReadyAndValidInterface(Logic(width: 4)),
        capacity: 4,
        memoryConfiguration:
            const MemoryConfiguration(backing: MemoryBacking.flop));
    await pool.build();

    expect(pool.memoryBinding.contract.implementationKind,
        SynchronousMemoryImplementationKind.synthesizable);
  });
}

class _PrefetchedPoolFixture {
  final int capacity;
  final List<int>? initiallyAvailableIndices;
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final quiesce = Logic();
  late final ReadyAndValidInterface<Logic> allocation;
  late final List<ReadyAndValidInterface<TagRelease>> releases;
  late final ReadyAndValidInterface<Logic> restore;
  late final ReadyValidPrefetchedIndexPool pool;

  _PrefetchedPoolFixture(
      {required this.capacity, this.initiallyAvailableIndices}) {
    final indexWidth = max(1, capacity.log2Ceil);
    allocation =
        ReadyAndValidInterface(Logic(name: 'allocation', width: indexWidth));
    releases = [
      for (var lane = 0; lane < 2; lane++)
        ReadyAndValidInterface(
            TagRelease(tagWidth: indexWidth, name: 'release$lane'))
    ];
    restore =
        ReadyAndValidInterface(Logic(name: 'restoreMask', width: capacity));
    pool = ReadyValidPrefetchedIndexPool(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        allocations: [allocation],
        releases: releases,
        restore: restore,
        capacity: capacity,
        memoryFunctor: synchronousRegisterFileFunctor,
        initiallyAvailableIndices: initiallyAvailableIndices);
  }

  Future<void> buildAndReset() async {
    await pool.build();
    unawaited(Simulator.run());
    reset.inject(1);
    quiesce.inject(0);
    allocation.ready.inject(0);
    clearReleases();
    restore.valid.inject(0);
    restore.data.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
  }

  Future<void> waitForRebuild() async {
    for (var cycle = 0; cycle < capacity + 4; cycle++) {
      if (pool.rebuilding.value == LogicValue.zero) {
        return;
      }
      await clk.nextPosedge;
      await clk.nextNegedge;
    }
    fail('Prefetched pool did not finish rebuilding.');
  }

  Future<void> waitForQuiesce() async {
    for (var cycle = 0; cycle < capacity + 8; cycle++) {
      if (pool.quiesced.value == LogicValue.one) {
        return;
      }
      await clk.nextPosedge;
      await clk.nextNegedge;
    }
    fail('Prefetched pool did not quiesce.');
  }

  Future<int> acceptAllocation() async {
    allocation.ready.inject(1);
    for (var cycle = 0; cycle < capacity + 8; cycle++) {
      await Simulator.tick();
      if (allocation.valid.value == LogicValue.one) {
        final index = allocation.data.value.toInt();
        await clk.nextPosedge;
        await clk.nextNegedge;
        allocation.ready.inject(0);
        await Simulator.tick();
        return index;
      }
      await clk.nextPosedge;
      await clk.nextNegedge;
    }
    fail('Prefetched allocation did not become valid.');
  }

  void clearReleases() {
    for (final release in releases) {
      release
        ..valid.inject(0)
        ..data.tag.inject(0);
    }
  }
}
