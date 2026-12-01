// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_synchronous_prefetched_counted_queue_test.dart
// Tests banked synchronous-memory counted queue prefetching.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

CompactedLanes<Logic> _countedLanes(String name) => CompactedLanes<Logic>(
      TypedLogicArray<Logic, LogicValue>(
        [3],
        ({name}) => Logic(name: name, width: 8),
        name: name,
      ),
      countWidth: 3,
      name: name,
    );

class _WorkItem extends LogicStructure {
  Logic get kind => elements[0];

  Logic get payload => elements[1];

  _WorkItem({String? name})
      : super(
          [
            Logic(name: 'kind', width: 2),
            Logic(name: 'payload', width: 10),
          ],
          name: name ?? 'workItem',
        );

  _WorkItem._clone(_WorkItem original, {String? name})
      : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name ?? original.name,
        );

  @override
  _WorkItem clone({String? name}) => _WorkItem._clone(this, name: name);
}

CompactedLanes<_WorkItem> _workItemLanes(String name) =>
    CompactedLanes<_WorkItem>(
      TypedLogicArray<_WorkItem, LogicValue>(
        [2],
        ({name}) => _WorkItem(name: name),
        name: name,
      ),
      countWidth: 2,
      name: name,
    );

class _Harness {
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic();
  final Logic flush = Logic();
  final Logic dequeueCount = Logic(width: 3);
  late final ReadyValidInterface<CompactedLanes<Logic>> upstream;
  late final ReadyValidInterface<CompactedLanes<Logic>> downstream;
  late final ReadyValidSynchronousPrefetchedCountedQueue<Logic> queue;

  _Harness({
    int capacity = 6,
    int bankCount = 3,
    int memoryReadLatency = 2,
    int? prefetchDepth,
  }) {
    upstream = ReadyAndValidInterface(_countedLanes('prefetchInput'));
    downstream = ReadyAndValidInterface(_countedLanes('prefetchOutput'));
    queue = ReadyValidSynchronousPrefetchedCountedQueue(
      clk: clk,
      reset: reset,
      flush: flush,
      upstream: upstream,
      downstream: downstream,
      dequeueCount: dequeueCount,
      capacity: capacity,
      bankingTopology: CountedQueueBankingTopology(
        capacity: capacity,
        laneCount: 3,
        bankCount: bankCount,
      ),
      memoryFunctor: synchronousRegisterFileFunctor,
      memoryReadLatency: memoryReadLatency,
      prefetchDepth: prefetchDepth,
    );
  }

  Future<void> start() async {
    await queue.build();
    unawaited(Simulator.run());
    reset.inject(1);
    flush.inject(0);
    dequeueCount.inject(1);
    upstream
      ..valid.inject(0)
      ..data.validCount.inject(0);
    for (final lane in upstream.data.lanes.arrayElements) {
      lane.inject(0);
    }
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
  }

  Future<void> add(List<int> values) async {
    upstream
      ..valid.inject(1)
      ..data.validCount.inject(values.length);
    for (var lane = 0;
        lane < upstream.data.lanes.arrayElements.length;
        lane++) {
      upstream.data.lanes.arrayElements[lane]
          .inject(lane < values.length ? values[lane] : 0);
    }
    await Simulator.tick();
    expect(upstream.ready.value, LogicValue.one);
    await clk.nextPosedge;
    upstream.valid.inject(0);
  }

  Future<void> waitForOutput({int limit = 12}) async {
    for (var cycle = 0;
        cycle < limit && downstream.valid.value != LogicValue.one;
        cycle++) {
      await clk.nextPosedge;
      await clk.nextNegedge;
    }
    expect(downstream.valid.value, LogicValue.one,
        reason: 'Prefetch did not produce a visible head.');
  }

  List<int> visible() => [
        for (final lane in downstream.data.lanes.arrayElements)
          lane.value.toInt(),
      ];
}

void main() {
  tearDown(Simulator.reset);

  test('prefetches ordered full-width windows across positive latency',
      () async {
    final harness = _Harness();
    await harness.start();
    await harness.add([0x10, 0x11, 0x12]);
    await harness.add([0x20, 0x21, 0x22]);

    expect(harness.queue.occupancy.value.toInt(), 6);
    expect(harness.downstream.valid.value, LogicValue.zero);
    expect(harness.queue.headRefillPending.value, LogicValue.one);

    await harness.waitForOutput();
    expect(harness.downstream.data.validCount.value.toInt(), 3);
    expect(harness.visible(), [0x10, 0x11, 0x12]);
    expect(harness.queue.responseOverflow.value, LogicValue.zero);
    expect(harness.queue.mismatchedMemoryResponse.value, LogicValue.zero);

    harness.dequeueCount.inject(3);
    harness.downstream.ready.inject(1);
    await harness.clk.nextPosedge;
    harness.downstream.ready.inject(0);
    await harness.waitForOutput();
    expect(harness.visible(), [0x20, 0x21, 0x22]);
    await Simulator.endSimulation();
  });

  test('retains a stalled partial prefetched head while the tail grows',
      () async {
    final harness = _Harness();
    await harness.start();
    await harness.add([0x30, 0x31]);
    await harness.waitForOutput();

    expect(harness.downstream.data.validCount.value.toInt(), 2);
    expect(harness.visible(), [0x30, 0x31, 0]);
    await harness.add([0x32, 0x33, 0x34]);
    for (var cycle = 0; cycle < 5; cycle++) {
      await harness.clk.nextPosedge;
    }

    expect(harness.queue.occupancy.value.toInt(), 5);
    expect(harness.downstream.data.validCount.value.toInt(), 2);
    expect(harness.visible(), [0x30, 0x31, 0]);

    harness.dequeueCount.inject(2);
    harness.downstream.ready.inject(1);
    await harness.clk.nextPosedge;
    harness.downstream.ready.inject(0);
    await harness.waitForOutput();
    expect(harness.visible(), [0x32, 0x33, 0x34]);
    await Simulator.endSimulation();
  });

  test('preserves order through full simultaneous replacement and wrap',
      () async {
    final harness = _Harness(capacity: 5, bankCount: 5);
    await harness.start();
    await harness.add([0x40, 0x41]);
    await harness.add([0x42, 0x43, 0x44]);
    await harness.waitForOutput();

    harness.upstream
      ..valid.inject(1)
      ..data.validCount.inject(2);
    harness.upstream.data.lanes.arrayElements[0].inject(0x50);
    harness.upstream.data.lanes.arrayElements[1].inject(0x51);
    harness.dequeueCount.inject(2);
    harness.downstream.ready.inject(1);
    await Simulator.tick();
    expect(harness.upstream.ready.value, LogicValue.one);
    await harness.clk.nextPosedge;
    harness.upstream.valid.inject(0);
    harness.downstream.ready.inject(0);

    await harness.waitForOutput();
    expect(harness.visible().take(3), [0x42, 0x43, 0x44]);
    harness.dequeueCount.inject(3);
    harness.downstream.ready.inject(1);
    await harness.clk.nextPosedge;
    harness.downstream.ready.inject(0);
    await harness.waitForOutput();
    expect(harness.visible().take(2), [0x50, 0x51]);
    await Simulator.endSimulation();
  });

  test('drops responses whose prefetch ownership was flushed', () async {
    final harness = _Harness(memoryReadLatency: 3);
    await harness.start();
    await harness.add([0x60, 0x61, 0x62]);
    await harness.clk.nextPosedge;

    harness.flush.inject(1);
    await harness.clk.nextPosedge;
    harness.flush.inject(0);
    var sawStaleResponse = false;
    for (var cycle = 0; cycle < 7; cycle++) {
      await harness.clk.nextNegedge;
      sawStaleResponse |= harness.queue.staleResponse.value == LogicValue.one;
      await harness.clk.nextPosedge;
    }

    expect(sawStaleResponse, isTrue);
    expect(harness.queue.occupancy.value.toInt(), 0);
    expect(harness.downstream.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('matches a randomized ordered reference model', () async {
    final harness = _Harness();
    final model = <int>[];
    final random = Random(0x6a11);
    var nextValue = 1;
    await harness.start();

    for (var cycle = 0; cycle < 180; cycle++) {
      final count = random.nextInt(4);
      final offered = [
        for (var lane = 0; lane < 3; lane++) nextValue++ & 0xff,
      ];
      final inputValid = random.nextBool();
      final outputReady = random.nextBool();
      final requested = random.nextInt(5);
      harness.upstream
        ..valid.inject(inputValid ? 1 : 0)
        ..data.validCount.inject(count);
      for (var lane = 0; lane < 3; lane++) {
        harness.upstream.data.lanes.arrayElements[lane].inject(offered[lane]);
      }
      harness.downstream.ready.inject(outputReady ? 1 : 0);
      harness.dequeueCount.inject(requested);
      await Simulator.tick();

      final visible = harness.downstream.valid.value == LogicValue.one;
      final visibleCount =
          visible ? harness.downstream.data.validCount.value.toInt() : 0;
      for (var lane = 0; lane < visibleCount; lane++) {
        expect(
          harness.downstream.data.lanes.arrayElements[lane].value.toInt(),
          model[lane],
          reason: 'cycle $cycle lane $lane',
        );
      }
      final removed = visible && outputReady
          ? requested == 0
              ? 1
              : min(requested, visibleCount)
          : 0;
      final inputCountValid = count > 0 && count <= 3;
      final expectedReady =
          !inputCountValid || count <= 6 - model.length + removed;
      expect(harness.upstream.ready.value.toBool(), expectedReady,
          reason: 'cycle $cycle input readiness');
      final accepted = inputValid && expectedReady && inputCountValid;

      await harness.clk.nextPosedge;
      model.removeRange(0, removed);
      if (accepted) {
        model.addAll(offered.take(count));
      }
      expect(harness.queue.occupancy.value.toInt(), model.length,
          reason: 'cycle $cycle occupancy');
      expect(harness.queue.responseOverflow.value, LogicValue.zero);
      expect(harness.queue.mismatchedMemoryResponse.value, LogicValue.zero);
      expect(harness.queue.unexpectedMemoryResponse.value, LogicValue.zero);
    }
    await Simulator.endSimulation();
  });

  test('preserves typed payloads through memory and the head cache', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final dequeueCount = Logic(width: 2);
    final upstream = ReadyAndValidInterface(_workItemLanes('workInput'));
    final downstream = ReadyAndValidInterface(_workItemLanes('workOutput'));
    final queue = ReadyValidSynchronousPrefetchedCountedQueue(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      dequeueCount: dequeueCount,
      capacity: 4,
      bankingTopology: CountedQueueBankingTopology(
        capacity: 4,
        laneCount: 2,
        bankCount: 2,
      ),
      memoryFunctor: synchronousRegisterFileFunctor,
      memoryReadLatency: 2,
    );
    await queue.build();
    unawaited(Simulator.run());
    reset.inject(1);
    dequeueCount.inject(2);
    upstream
      ..valid.inject(0)
      ..data.validCount.inject(0);
    downstream.ready.inject(0);
    for (final lane in upstream.data.lanes.arrayElements) {
      lane
        ..kind.inject(0)
        ..payload.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    upstream
      ..valid.inject(1)
      ..data.validCount.inject(2);
    upstream.data.lanes.arrayElements[0]
      ..kind.inject(1)
      ..payload.inject(0x155);
    upstream.data.lanes.arrayElements[1]
      ..kind.inject(2)
      ..payload.inject(0x2aa);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    for (var cycle = 0;
        cycle < 8 && downstream.valid.value != LogicValue.one;
        cycle++) {
      await clk.nextPosedge;
      await clk.nextNegedge;
    }

    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.lanes.arrayElements[0].kind.value.toInt(), 1);
    expect(
      downstream.data.lanes.arrayElements[0].payload.value.toInt(),
      0x155,
    );
    expect(downstream.data.lanes.arrayElements[1].kind.value.toInt(), 2);
    expect(
      downstream.data.lanes.arrayElements[1].payload.value.toInt(),
      0x2aa,
    );
    await Simulator.endSimulation();
  });

  test('resolves one external SRAM binding per bank', () async {
    final memory = externalSynchronousRamFunctor(
      definitionName: 'target_counted_queue_sram_1r1w',
      supportedReadUnderWrite: const {
        SynchronousRamReadUnderWrite.readFirst,
      },
    );
    final upstream =
        ReadyAndValidInterface(_countedLanes('externalPrefetchInput'));
    final downstream =
        ReadyAndValidInterface(_countedLanes('externalPrefetchOutput'));
    final queue = ReadyValidSynchronousPrefetchedCountedQueue(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstream: upstream,
      downstream: downstream,
      dequeueCount: Logic(width: 3),
      capacity: 6,
      bankingTopology: CountedQueueBankingTopology(
        capacity: 6,
        laneCount: 3,
        bankCount: 3,
      ),
      memoryFunctor: memory,
      memoryReadLatency: 2,
    );
    await queue.build();

    final systemVerilog = queue.dumpSystemVerilog();
    expect(
      'target_counted_queue_sram_1r1w #('.allMatches(systemVerilog).length,
      3,
    );
    expect(systemVerilog, contains('.DEPTH(2)'));
    expect(systemVerilog, contains('.READ_LATENCY(2)'));
    expect(systemVerilog, contains('.READ_UNDER_WRITE("READ_FIRST")'));
  });

  test('rejects shallow caches and incompatible topology', () {
    expect(() => _Harness(prefetchDepth: 2), throwsArgumentError);
    expect(
        _Harness(prefetchDepth: 3).queue.sustainsFullWidthThroughput, isFalse);
    expect(_Harness().queue.sustainsFullWidthThroughput, isTrue);
    expect(
      () => _Harness(capacity: 5),
      throwsArgumentError,
    );
  });

  test('selects bank memories from one backing policy', () {
    final upstream = ReadyAndValidInterface(_countedLanes('policyInput'));
    final downstream = ReadyAndValidInterface(_countedLanes('policyOutput'));
    final queue = ReadyValidSynchronousPrefetchedCountedQueue<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstream: upstream,
      downstream: downstream,
      dequeueCount: Logic(width: 3),
      capacity: 6,
      bankingTopology: CountedQueueBankingTopology(
        capacity: 6,
        laneCount: 3,
        bankCount: 3,
      ),
      memoryConfiguration:
          const MemoryConfiguration(backing: MemoryBacking.flop),
    );

    expect(queue.memoryFunctor.identity, 'registers');
  });
}
