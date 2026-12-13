// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_synchronous_cached_head_shared_multi_queue_test.dart
// Tests memory-backed shared queues with parallel cached heads.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Harness {
  final Logic clk;
  final Logic reset;
  final Logic flush;
  final ReadyValidInterface<PoolRequest<Logic>> enqueue;
  final ReadyValidInterface<Logic> dequeueRequest;
  late final ReadyValidSynchronousCachedHeadSharedMultiQueue<Logic> queue;

  _Harness({
    int queueCount = 3,
    int capacity = 5,
    int memoryReadLatency = 2,
  })  : clk = SimpleClockGenerator(10).clk,
        reset = Logic(),
        flush = Logic(),
        enqueue = ReadyAndValidInterface(
          PoolRequest(
            Logic(width: 8, name: 'memoryBackedHeadData'),
            poolCount: queueCount,
          ),
        ),
        dequeueRequest = ReadyAndValidInterface(
          Logic(name: 'selectedQueue', width: max(1, queueCount.log2Ceil)),
        ) {
    queue = ReadyValidSynchronousCachedHeadSharedMultiQueue(
      clk: clk,
      reset: reset,
      flush: flush,
      enqueue: enqueue,
      dequeueRequest: dequeueRequest,
      queueCount: queueCount,
      capacity: capacity,
      payloadMemoryFunctor: synchronousRegisterFileFunctor,
      linkMemoryFunctor: synchronousRegisterFileFunctor,
      memoryReadLatency: memoryReadLatency,
    );
  }

  Future<void> start() async {
    await queue.build();
    unawaited(Simulator.run());
    reset.inject(1);
    flush.inject(0);
    enqueue
      ..valid.inject(0)
      ..data.pool.inject(0)
      ..data.data.inject(0);
    dequeueRequest
      ..valid.inject(0)
      ..data.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
  }

  Future<void> add(int selectedQueue, int data) async {
    enqueue
      ..valid.inject(1)
      ..data.pool.inject(selectedQueue)
      ..data.data.inject(data);
    await Simulator.tick();
    expect(enqueue.ready.value, LogicValue.one);
    await clk.nextPosedge;
    enqueue.valid.inject(0);
  }

  Future<void> remove(int selectedQueue) async {
    dequeueRequest
      ..valid.inject(1)
      ..data.inject(selectedQueue);
    await Simulator.tick();
    expect(dequeueRequest.ready.value, LogicValue.one);
    await clk.nextPosedge;
    dequeueRequest.valid.inject(0);
  }

  Future<void> waitForHead(int selectedQueue) async {
    for (var cycle = 0;
        cycle < 8 &&
            queue.headAvailableQueues.value[selectedQueue] != LogicValue.one;
        cycle++) {
      await clk.nextPosedge;
      await clk.nextNegedge;
    }
    expect(
      queue.headAvailableQueues.value[selectedQueue],
      LogicValue.one,
      reason: 'Queue $selectedQueue did not complete its head refill.',
    );
  }
}

void main() {
  tearDown(Simulator.reset);

  test('refills correctly at the default one-cycle memory latency', () async {
    final harness = _Harness(queueCount: 1, memoryReadLatency: 1);
    await harness.start();
    await harness.add(0, 0x08);
    await harness.add(0, 0x09);

    await harness.remove(0);
    expect(harness.queue.headRefillPendingQueues.value, LogicValue.one);
    await harness.waitForHead(0);
    expect(harness.queue.queueHeads.single.value.toInt(), 0x09);
    expect(harness.queue.queueOccupancies.single.value.toInt(), 1);
    await Simulator.endSimulation();
  });

  test('refills one queue without hiding unrelated cached heads', () async {
    final harness = _Harness();
    await harness.start();
    await harness.add(0, 0x10);
    await harness.add(0, 0x11);
    await harness.add(0, 0x12);
    await harness.add(1, 0x20);

    expect(harness.queue.queueHeads[0].value.toInt(), 0x10);
    expect(harness.queue.queueHeads[1].value.toInt(), 0x20);
    await harness.remove(0);
    expect(harness.queue.nonEmptyQueues.value.toInt(), 0x3);
    expect(harness.queue.headAvailableQueues.value[0], LogicValue.zero);
    expect(harness.queue.headRefillPendingQueues.value[0], LogicValue.one);
    expect(harness.queue.headAvailableQueues.value[1], LogicValue.one);

    await harness.remove(1);
    expect(harness.queue.queueOccupancies[1].value.toInt(), 0);
    await harness.waitForHead(0);
    expect(harness.queue.queueHeads[0].value.toInt(), 0x11);
    expect(harness.queue.mismatchedMemoryResponse.value, LogicValue.zero);
    expect(harness.queue.corruptRefillResponse.value, LogicValue.zero);

    await harness.remove(0);
    await harness.waitForHead(0);
    expect(harness.queue.queueHeads[0].value.toInt(), 0x12);
    await Simulator.endSimulation();
  });

  test('forwards an append into a pending single-entry refill', () async {
    final harness = _Harness(queueCount: 1, capacity: 3);
    await harness.start();
    await harness.add(0, 0x30);
    await harness.add(0, 0x31);

    await harness.remove(0);
    expect(harness.queue.headRefillPendingQueues.value, LogicValue.one);
    await harness.add(0, 0x32);
    await harness.waitForHead(0);
    expect(harness.queue.queueHeads.single.value.toInt(), 0x31);
    expect(harness.queue.queueOccupancies.single.value.toInt(), 2);

    await harness.remove(0);
    await harness.waitForHead(0);
    expect(harness.queue.queueHeads.single.value.toInt(), 0x32);
    await Simulator.endSimulation();
  });

  test('forwards a simultaneous two-entry dequeue and append', () async {
    final harness = _Harness(queueCount: 1, capacity: 3);
    await harness.start();
    await harness.add(0, 0x38);
    await harness.add(0, 0x39);

    harness.dequeueRequest
      ..valid.inject(1)
      ..data.inject(0);
    harness.enqueue
      ..valid.inject(1)
      ..data.pool.inject(0)
      ..data.data.inject(0x3a);
    await Simulator.tick();
    expect(harness.dequeueRequest.ready.value, LogicValue.one);
    expect(harness.enqueue.ready.value, LogicValue.one);
    await harness.clk.nextPosedge;
    harness.dequeueRequest.valid.inject(0);
    harness.enqueue.valid.inject(0);

    await harness.waitForHead(0);
    expect(harness.queue.queueHeads.single.value.toInt(), 0x39);
    expect(harness.queue.queueOccupancies.single.value.toInt(), 2);
    await harness.remove(0);
    await harness.waitForHead(0);
    expect(harness.queue.queueHeads.single.value.toInt(), 0x3a);
    expect(harness.queue.corruptRefillResponse.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('drops a pre-flush refill response without corrupting new traffic',
      () async {
    final harness = _Harness(queueCount: 2, capacity: 3, memoryReadLatency: 3);
    await harness.start();
    await harness.add(0, 0x40);
    await harness.add(0, 0x41);
    await harness.add(1, 0x42);
    await harness.remove(0);

    harness.flush.inject(1);
    harness.enqueue
      ..valid.inject(1)
      ..data.pool.inject(1)
      ..data.data.inject(0x43);
    harness.dequeueRequest
      ..valid.inject(1)
      ..data.inject(1);
    await Simulator.tick();
    expect(harness.enqueue.ready.value, LogicValue.zero);
    expect(harness.dequeueRequest.ready.value, LogicValue.zero);
    expect(harness.queue.headAvailableQueues.value.toInt(), 0);
    expect(harness.queue.dequeueAcceptedQueues.value.toInt(), 0);
    await harness.clk.nextPosedge;
    harness.enqueue.valid.inject(0);
    harness.dequeueRequest.valid.inject(0);
    harness.flush.inject(0);
    await harness.add(0, 0x50);
    var sawStaleResponse = false;
    for (var cycle = 0; cycle < 6; cycle++) {
      await harness.clk.nextNegedge;
      sawStaleResponse |= harness.queue.staleResponse.value == LogicValue.one;
      await harness.clk.nextPosedge;
    }

    expect(sawStaleResponse, isTrue);
    expect(harness.queue.queueOccupancies[0].value.toInt(), 1);
    expect(harness.queue.queueOccupancies[1].value.toInt(), 0);
    expect(harness.queue.headAvailableQueues.value.toInt(), 1);
    expect(harness.queue.queueHeads[0].value.toInt(), 0x50);
    expect(harness.queue.corruptRefillResponse.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('matches logical queues through randomized refill interleavings',
      () async {
    const queueCount = 3;
    final harness = _Harness();
    final model = List.generate(queueCount, (_) => Queue<int>());
    final random = Random(11);
    await harness.start();

    for (var cycle = 0; cycle < 180; cycle++) {
      if (cycle > 0 && cycle % 47 == 0) {
        harness.enqueue.valid.inject(0);
        harness.dequeueRequest.valid.inject(0);
        harness.flush.inject(1);
        await harness.clk.nextPosedge;
        harness.flush.inject(0);
        for (final queue in model) {
          queue.clear();
        }
        continue;
      }

      final enqueueQueue = random.nextInt(queueCount);
      final dequeueQueue = random.nextInt(queueCount);
      final enqueueValid = random.nextBool();
      final dequeueValid = random.nextBool();
      final enqueueData = cycle + 1;
      harness.enqueue
        ..valid.inject(enqueueValid ? 1 : 0)
        ..data.pool.inject(enqueueQueue)
        ..data.data.inject(enqueueData);
      harness.dequeueRequest
        ..valid.inject(dequeueValid ? 1 : 0)
        ..data.inject(dequeueQueue);
      await Simulator.tick();

      final dequeueAccepted =
          dequeueValid && harness.dequeueRequest.ready.value == LogicValue.one;
      final enqueueAccepted =
          enqueueValid && harness.enqueue.ready.value == LogicValue.one;
      if (dequeueAccepted) {
        expect(model[dequeueQueue], isNotEmpty);
        model[dequeueQueue].removeFirst();
      }
      if (enqueueAccepted) {
        model[enqueueQueue].addLast(enqueueData);
      }
      await harness.clk.nextPosedge;
      await harness.clk.nextNegedge;

      expect(
        harness.queue.queueOccupancies
            .map((count) => count.value.toInt())
            .toList(),
        model.map((queue) => queue.length).toList(),
        reason: 'Occupancy mismatch after cycle $cycle.',
      );
      expect(
        harness.queue.occupancy.value.toInt(),
        model.fold(0, (total, queue) => total + queue.length),
      );
      for (var queue = 0; queue < queueCount; queue++) {
        final available =
            harness.queue.headAvailableQueues.value[queue] == LogicValue.one;
        if (available) {
          expect(model[queue], isNotEmpty);
          expect(
            harness.queue.queueHeads[queue].value.toInt(),
            model[queue].first,
            reason: 'Head mismatch for queue $queue after cycle $cycle.',
          );
        }
      }
      expect(harness.queue.mismatchedMemoryResponse.value, LogicValue.zero);
      expect(harness.queue.corruptRefillResponse.value, LogicValue.zero);
    }

    await Simulator.endSimulation();
  });

  test('rejects backing memories without read-first collision support', () {
    final writeFirstOnlyMemory = externalSynchronousRamFunctor(
      definitionName: 'write_first_only_shared_queue_sram',
      supportedReadUnderWrite: const {
        SynchronousRamReadUnderWrite.writeFirst,
      },
    );
    expect(
      () => ReadyValidSynchronousCachedHeadSharedMultiQueue<Logic>(
        clk: Logic(name: 'clk'),
        reset: Logic(name: 'reset'),
        enqueue: ReadyAndValidInterface(
          PoolRequest(
            Logic(width: 8, name: 'payload'),
            poolCount: 2,
          ),
        ),
        dequeueRequest: ReadyAndValidInterface(Logic(name: 'selectedQueue')),
        queueCount: 2,
        capacity: 4,
        payloadMemoryFunctor: writeFirstOnlyMemory,
        linkMemoryFunctor: synchronousRegisterFileFunctor,
      ),
      throwsArgumentError,
    );
  });

  test('resolves independent external payload and link SRAM bindings',
      () async {
    final payloadMemory = externalSynchronousRamFunctor(
      definitionName: 'target_shared_payload_sram_1r1w',
      supportedReadUnderWrite: const {
        SynchronousRamReadUnderWrite.readFirst,
      },
    );
    final linkMemory = externalSynchronousRamFunctor(
      definitionName: 'target_shared_link_sram_1r1w',
      supportedReadUnderWrite: const {
        SynchronousRamReadUnderWrite.readFirst,
      },
    );
    final queue = ReadyValidSynchronousCachedHeadSharedMultiQueue<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      enqueue: ReadyAndValidInterface(
        PoolRequest(
          Logic(width: 32, name: 'externalPayload'),
          poolCount: 4,
        ),
      ),
      dequeueRequest:
          ReadyAndValidInterface(Logic(width: 2, name: 'selectedQueue')),
      queueCount: 4,
      capacity: 16,
      payloadMemoryFunctor: payloadMemory,
      linkMemoryFunctor: linkMemory,
      memoryReadLatency: 2,
    );
    await queue.build();

    final systemVerilog = queue.dumpSystemVerilog();
    expect(systemVerilog, contains('target_shared_payload_sram_1r1w #('));
    expect(systemVerilog, contains('target_shared_link_sram_1r1w #('));
    expect(systemVerilog, contains('.DEPTH(16)'));
    expect(systemVerilog, contains('.READ_LATENCY(2)'));
    expect(systemVerilog, contains('.READ_UNDER_WRITE("READ_FIRST")'));
  });

  test('selects both memories from one backing policy', () async {
    final queue = ReadyValidSynchronousCachedHeadSharedMultiQueue<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      enqueue: ReadyAndValidInterface(
        PoolRequest(
          Logic(width: 8, name: 'policyPayload'),
          poolCount: 2,
        ),
      ),
      dequeueRequest: ReadyAndValidInterface(Logic(name: 'policyQueue')),
      queueCount: 2,
      capacity: 4,
      memoryConfiguration:
          const MemoryConfiguration(backing: MemoryBacking.flop),
    );
    await queue.build();

    expect(queue.payloadMemoryFunctor.identity, 'registers');
    expect(queue.linkMemoryFunctor.identity, 'registers');
  });
}
