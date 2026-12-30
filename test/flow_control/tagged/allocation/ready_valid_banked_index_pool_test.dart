// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_banked_index_pool_test.dart
// Tests banked multi-lane index allocation and recovery.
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

  test('offers one independent global index from each interleaved bank',
      () async {
    final fixture = _BankedPoolFixture(
        capacity: 8, initiallyAvailableIndices: [4, 5, 6, 7]);
    await fixture.buildAndReset();
    final systemVerilog = fixture.pool.dumpSystemVerilog();
    expect(systemVerilog, contains('module ReadyValidBankedIndexPool_'));
    expect(systemVerilog, contains('module ReadyValidMultiIndexPool_'));

    expect(fixture.allocations[0].data.value.toInt(), 4);
    expect(fixture.allocations[1].data.value.toInt(), 5);
    fixture.allocations[1].ready.inject(1);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    fixture.allocations[1].ready.inject(0);
    expect(fixture.pool.allocatedMask.value.toInt(), 0x2f);
    expect(fixture.allocations[0].data.value.toInt(), 4,
        reason: 'A stalled bank offer remains irrevocable.');
    expect(fixture.allocations[1].data.value.toInt(), 7);
    expect(fixture.pool.retainedAllocationLanes.value.toInt(), 1);
    await Simulator.endSimulation();
  });

  test('accepts simultaneous ordered releases into one bank', () async {
    final fixture = _BankedPoolFixture(capacity: 8);
    await fixture.buildAndReset();
    for (final allocation in fixture.allocations) {
      allocation.ready.inject(1);
    }
    for (var cycle = 0; cycle < 4; cycle++) {
      await fixture.clk.nextPosedge;
    }
    for (final allocation in fixture.allocations) {
      allocation.ready.inject(0);
    }
    expect(fixture.pool.allocatedMask.value.toInt(), 0xff);

    fixture.releases[0]
      ..valid.inject(1)
      ..data.tag.inject(0);
    fixture.releases[1]
      ..valid.inject(1)
      ..data.tag.inject(2);
    await Simulator.tick();
    expect(fixture.releases[0].ready.value, LogicValue.one);
    expect(fixture.releases[1].ready.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    fixture.clearReleases();
    expect(fixture.pool.allocatedMask.value.toInt(), 0xfa);
    expect(fixture.allocations[0].valid.value, LogicValue.one);
    expect(fixture.allocations[0].data.value.toInt(), 0);
    expect(fixture.allocations[1].valid.value, LogicValue.zero);

    fixture.releases[0]
      ..valid.inject(1)
      ..data.tag.inject(0);
    fixture.releases[1]
      ..valid.inject(1)
      ..data.tag.inject(0);
    await Simulator.tick();
    expect(fixture.pool.doubleReleases.value.toInt(), 3,
        reason: 'Both returns target an already free global identity.');
    await Simulator.endSimulation();
  });

  test('restores a global ownership mask atomically across banks', () async {
    final fixture = _BankedPoolFixture(capacity: 8);
    await fixture.buildAndReset();

    fixture.quiesce.inject(1);
    fixture.restore
      ..valid.inject(1)
      ..data.inject(0xaa);
    await Simulator.tick();
    expect(fixture.pool.quiesced.value, LogicValue.one);
    expect(fixture.restore.ready.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    fixture.restore.valid.inject(0);
    expect(fixture.pool.allocatedMask.value.toInt(), 0xaa);
    expect(
        fixture.pool.allocatedMasksAfterAllocationPrefixes.first.value.toInt(),
        0xaa);

    fixture.quiesce.inject(0);
    await Simulator.tick();
    expect(fixture.allocations[0].valid.value, LogicValue.one);
    expect(fixture.allocations[0].data.value.toInt(), 0);
    expect(fixture.allocations[1].valid.value, LogicValue.zero,
        reason: 'Every interleaved odd-bank index is allocated by the mask.');
    await Simulator.endSimulation();
  });

  test('supports contiguous bank placement and invalid global tags', () async {
    final fixture = _BankedPoolFixture(
        capacity: 6, bankingPolicy: MemoryBankingPolicy.contiguous);
    await fixture.buildAndReset();

    expect(fixture.allocations[0].data.value.toInt(), 0);
    expect(fixture.allocations[1].data.value.toInt(), 3);
    fixture.releases[0]
      ..valid.inject(1)
      ..data.tag.inject(7);
    await Simulator.tick();
    expect(fixture.releases[0].ready.value, LogicValue.one);
    expect(fixture.pool.invalidReleases.value[0], LogicValue.one);
    await Simulator.endSimulation();
  });

  test('uses prefetched register-backed banks through the same contract',
      () async {
    final fixture = _BankedPoolFixture(
        capacity: 8,
        initiallyAvailableIndices: [4, 5, 6, 7],
        bankImplementation: readyValidPrefetchedIndexPoolFunctor());
    await fixture.buildAndReset();
    await fixture.waitForBankRebuilds();

    expect(
        fixture.pool.banks, everyElement(isA<ReadyValidPrefetchedIndexPool>()));
    await fixture.waitForAllocationOffers();
    expect(fixture.allocations[0].data.value.toInt(), 4);
    expect(fixture.allocations[1].data.value.toInt(), 5);

    fixture.quiesce.inject(1);
    for (final allocation in fixture.allocations) {
      allocation.ready.inject(1);
    }
    await fixture.waitForQuiesce();
    fixture.restore
      ..valid.inject(1)
      ..data.inject(0xaa);
    await Simulator.tick();
    expect(fixture.restore.ready.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    fixture.restore.valid.inject(0);
    for (final allocation in fixture.allocations) {
      allocation.ready.inject(0);
    }
    fixture.quiesce.inject(0);
    await fixture.waitForBankRebuilds();
    await fixture.waitForAllocationOffers(expectedValidMask: 1);
    expect(fixture.allocations[0].data.value.toInt(), 0);
    expect(fixture.allocations[1].valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('emits one external SRAM instance per prefetched bank', () async {
    const capacity = 16;
    const bankCount = 2;
    final allocations = [
      for (var bank = 0; bank < bankCount; bank++)
        ReadyAndValidInterface(Logic(width: 4))
    ];
    final releases = [
      ReadyAndValidInterface(TagRelease(tagWidth: 4)),
      ReadyAndValidInterface(TagRelease(tagWidth: 4))
    ];
    final pool = ReadyValidBankedIndexPool(
        clk: Logic(name: 'clk'),
        reset: Logic(name: 'reset'),
        quiesce: Logic(name: 'quiesce'),
        allocations: allocations,
        releases: releases,
        restore: ReadyAndValidInterface(Logic(width: capacity)),
        capacity: capacity,
        bankImplementation: readyValidPrefetchedIndexPoolFunctor(
            memoryFunctor: externalSynchronousRamFunctor(
                definitionName: 'target_banked_free_sram_1r1w',
                supportedReadUnderWrite: const {
                  SynchronousRamReadUnderWrite.readFirst
                }),
            memoryReadLatency: 2,
            prefetchDepth: 3));
    await pool.build();

    final systemVerilog = pool.dumpSystemVerilog();
    // Equal banks share one generated definition, so count the instances in
    // the hierarchy rather than their text in the generated SystemVerilog.
    Iterable<Module> hierarchy(Module module) sync* {
      yield module;
      for (final child in module.subModules) {
        yield* hierarchy(child);
      }
    }

    expect(
        hierarchy(pool).where((module) =>
            module.definitionName == 'target_banked_free_sram_1r1w'),
        hasLength(bankCount));
    expect(systemVerilog, contains('target_banked_free_sram_1r1w #('));
    expect(systemVerilog, contains('.DEPTH(8)'));
    expect(systemVerilog, contains('.WIDTH(3)'));
    expect(systemVerilog, contains('.READ_LATENCY(2)'));
    expect(
        RegExp(r'module\s+target_banked_free_sram_1r1w')
            .hasMatch(systemVerilog),
        isFalse);
  });

  test('banked pool definitions distinguish release buffer depths', () {
    ReadyValidBankedIndexPool pool(int depth) => _BankedPoolFixture(
          capacity: 8,
          bankImplementation:
              readyValidPrefetchedIndexPoolFunctor(releaseBufferDepth: depth),
        ).pool;
    final shallow = pool(2);
    final deep = pool(4);
    expect(shallow.definitionName, isNot(deep.definitionName));
    Iterable<int> releaseDepths(ReadyValidBankedIndexPool pool) => pool.banks
        .whereType<ReadyValidPrefetchedIndexPool>()
        .map((bank) => bank.releaseBufferDepth);
    expect(releaseDepths(shallow), [2, 2]);
    expect(releaseDepths(deep), [4, 4]);
  });
}

class _BankedPoolFixture {
  final int capacity;
  final List<int>? initiallyAvailableIndices;
  final MemoryBankingPolicy bankingPolicy;
  final RestorableMultiIndexAllocatorFunctor? bankImplementation;
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final quiesce = Logic();
  late final List<ReadyAndValidInterface<Logic>> allocations;
  late final List<ReadyAndValidInterface<TagRelease>> releases;
  late final ReadyAndValidInterface<Logic> restore;
  late final ReadyValidBankedIndexPool pool;

  _BankedPoolFixture(
      {required this.capacity,
      this.initiallyAvailableIndices,
      this.bankingPolicy = MemoryBankingPolicy.interleaved,
      this.bankImplementation}) {
    final indexWidth = max(1, capacity.log2Ceil);
    allocations = [
      for (var bank = 0; bank < 2; bank++)
        ReadyAndValidInterface(
            Logic(name: 'allocation$bank', width: indexWidth))
    ];
    releases = [
      for (var lane = 0; lane < 2; lane++)
        ReadyAndValidInterface(
            TagRelease(tagWidth: indexWidth, name: 'release$lane'))
    ];
    restore =
        ReadyAndValidInterface(Logic(name: 'restoreMask', width: capacity));
    pool = ReadyValidBankedIndexPool(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        allocations: allocations,
        releases: releases,
        restore: restore,
        capacity: capacity,
        initiallyAvailableIndices: initiallyAvailableIndices,
        bankingPolicy: bankingPolicy,
        bankImplementation: bankImplementation);
  }

  Future<void> buildAndReset() async {
    await pool.build();
    unawaited(Simulator.run());
    reset.inject(1);
    quiesce.inject(0);
    for (final allocation in allocations) {
      allocation.ready.inject(0);
    }
    clearReleases();
    restore.valid.inject(0);
    restore.data.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    await Simulator.tick();
  }

  void clearReleases() {
    for (final release in releases) {
      release
        ..valid.inject(0)
        ..data.tag.inject(0);
    }
  }

  Future<void> waitForBankRebuilds() async {
    for (var cycle = 0; cycle < capacity + 8; cycle++) {
      final rebuilding = pool.banks
          .whereType<ReadyValidPrefetchedIndexPool>()
          .any((bank) => bank.rebuilding.value == LogicValue.one);
      if (!rebuilding) {
        return;
      }
      await clk.nextPosedge;
      await clk.nextNegedge;
    }
    fail('Prefetched banks did not finish rebuilding.');
  }

  Future<void> waitForAllocationOffers({int expectedValidMask = 3}) async {
    for (var cycle = 0; cycle < capacity + 8; cycle++) {
      await Simulator.tick();
      final validMask = [for (final allocation in allocations) allocation.valid]
          .rconcat()
          .value
          .toInt();
      if (validMask == expectedValidMask) {
        return;
      }
      await clk.nextPosedge;
      await clk.nextNegedge;
    }
    fail('Allocation offers did not reach mask $expectedValidMask.');
  }

  Future<void> waitForQuiesce() async {
    for (var cycle = 0; cycle < capacity + 16; cycle++) {
      if (pool.quiesced.value == LogicValue.one) {
        return;
      }
      await clk.nextPosedge;
      await clk.nextNegedge;
    }
    fail('Banked allocator did not quiesce.');
  }
}
