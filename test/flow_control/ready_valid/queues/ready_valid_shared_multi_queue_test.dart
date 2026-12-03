// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_shared_multi_queue_test.dart
// Tests register-backed shared-capacity logical queues.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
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
  final ReadyValidInterface<PoolRequest<Logic>> dequeueResponse;
  late final ReadyValidSharedMultiQueue<Logic> queue;

  _Harness({int queueCount = 3, int capacity = 4})
      : clk = SimpleClockGenerator(10).clk,
        reset = Logic(),
        flush = Logic(),
        enqueue = ReadyAndValidInterface(
          PoolRequest(
            Logic(width: 8, name: 'sharedQueueData'),
            poolCount: queueCount,
          ),
        ),
        dequeueRequest = ReadyAndValidInterface(
          Logic(name: 'selectedQueue', width: max(1, queueCount.log2Ceil)),
        ),
        dequeueResponse = ReadyValidInterface(
          PoolRequest(
            Logic(width: 8, name: 'sharedQueueData'),
            poolCount: queueCount,
          ),
        ) {
    queue = ReadyValidSharedMultiQueue(
      clk: clk,
      reset: reset,
      flush: flush,
      enqueue: enqueue,
      dequeueRequest: dequeueRequest,
      dequeueResponse: dequeueResponse,
      queueCount: queueCount,
      capacity: capacity,
    );
  }

  Future<void> start() async {
    await queue.build();
    unawaited(Simulator.run());
    reset.inject(1);
    flush.inject(0);
    enqueue
      ..valid.inject(0)
      ..data.data.inject(0)
      ..data.pool.inject(0);
    dequeueRequest
      ..valid.inject(0)
      ..data.inject(0);
    dequeueResponse.ready.inject(1);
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

  Future<void> request(int selectedQueue) async {
    dequeueRequest
      ..valid.inject(1)
      ..data.inject(selectedQueue);
    await Simulator.tick();
    expect(dequeueRequest.ready.value, LogicValue.one);
    await clk.nextPosedge;
    dequeueRequest.valid.inject(0);
  }
}

void main() {
  tearDown(Simulator.reset);

  test('shares capacity while preserving order independently per queue',
      () async {
    final harness = _Harness();
    await harness.start();

    await harness.add(0, 0x10);
    await harness.add(1, 0x20);
    await harness.add(0, 0x11);
    await harness.add(2, 0x30);

    expect(harness.queue.occupancy.value.toInt(), 4);
    expect(harness.queue.availableCount.value.toInt(), 0);
    expect(harness.queue.full.value, LogicValue.one);
    expect(harness.queue.queueOccupancies.map((count) => count.value.toInt()),
        [2, 1, 1]);
    expect(harness.queue.nonEmptyQueues.value.toInt(), 0x7);

    await harness.request(0);
    expect(harness.dequeueResponse.valid.value, LogicValue.one);
    expect(harness.dequeueResponse.data.pool.value.toInt(), 0);
    expect(harness.dequeueResponse.data.data.value.toInt(), 0x10);
    await harness.request(1);
    expect(harness.dequeueResponse.data.pool.value.toInt(), 1);
    expect(harness.dequeueResponse.data.data.value.toInt(), 0x20);
    await harness.request(0);
    expect(harness.dequeueResponse.data.pool.value.toInt(), 0);
    expect(harness.dequeueResponse.data.data.value.toInt(), 0x11);

    expect(harness.queue.queueOccupancies.map((count) => count.value.toInt()),
        [0, 0, 1]);
    await Simulator.endSimulation();
  });

  test('reuses a released slot while full and retains a stalled response',
      () async {
    final harness = _Harness(queueCount: 2, capacity: 2);
    await harness.start();
    await harness.add(0, 0x40);
    await harness.add(0, 0x41);
    expect(harness.queue.full.value, LogicValue.one);

    harness.dequeueResponse.ready.inject(0);
    harness.dequeueRequest
      ..valid.inject(1)
      ..data.inject(0);
    harness.enqueue
      ..valid.inject(1)
      ..data.pool.inject(1)
      ..data.data.inject(0x50);
    await Simulator.tick();
    expect(harness.dequeueRequest.ready.value, LogicValue.one);
    expect(harness.enqueue.ready.value, LogicValue.one,
        reason: 'The dequeued head slot is eligible for immediate reuse.');
    await harness.clk.nextPosedge;
    harness.dequeueRequest.valid.inject(0);
    harness.enqueue.valid.inject(0);

    expect(harness.queue.occupancy.value.toInt(), 2);
    expect(harness.queue.queueOccupancies[0].value.toInt(), 1);
    expect(harness.queue.queueOccupancies[1].value.toInt(), 1);
    expect(harness.dequeueResponse.data.data.value.toInt(), 0x40);

    harness.dequeueRequest.data.inject(1);
    await harness.clk.nextPosedge;
    expect(harness.dequeueResponse.valid.value, LogicValue.one);
    expect(harness.dequeueResponse.data.pool.value.toInt(), 0);
    expect(harness.dequeueResponse.data.data.value.toInt(), 0x40,
        reason: 'A stalled response must retain payload and queue identity.');

    harness.dequeueResponse.ready.inject(1);
    await harness.clk.nextPosedge;
    await harness.request(0);
    expect(harness.dequeueResponse.data.data.value.toInt(), 0x41);
    await harness.request(1);
    expect(harness.dequeueResponse.data.data.value.toInt(), 0x50);
    await Simulator.endSimulation();
  });

  test('simultaneous same-queue dequeue and append preserves linked order',
      () async {
    final harness = _Harness(queueCount: 1, capacity: 3);
    await harness.start();
    await harness.add(0, 0x60);
    await harness.add(0, 0x61);
    await harness.add(0, 0x62);

    harness.dequeueResponse.ready.inject(0);
    harness.dequeueRequest
      ..valid.inject(1)
      ..data.inject(0);
    harness.enqueue
      ..valid.inject(1)
      ..data.pool.inject(0)
      ..data.data.inject(0x63);
    await Simulator.tick();
    expect(harness.dequeueRequest.ready.value, LogicValue.one);
    expect(harness.enqueue.ready.value, LogicValue.one);
    await harness.clk.nextPosedge;
    harness.dequeueRequest.valid.inject(0);
    harness.enqueue.valid.inject(0);

    expect(harness.dequeueResponse.data.data.value.toInt(), 0x60);
    expect(harness.queue.queueOccupancies[0].value.toInt(), 3);
    harness.dequeueResponse.ready.inject(1);
    await harness.clk.nextPosedge;

    for (final expected in [0x61, 0x62, 0x63]) {
      await harness.request(0);
      expect(harness.dequeueResponse.data.data.value.toInt(), expected);
    }
    await Simulator.endSimulation();
  });

  test('reports invalid selections, empty queues, exhaustion, and flush',
      () async {
    final harness = _Harness(capacity: 1);
    await harness.start();

    harness.enqueue
      ..valid.inject(1)
      ..data.pool.inject(3)
      ..data.data.inject(0xaa);
    await Simulator.tick();
    expect(harness.enqueue.ready.value, LogicValue.zero);
    expect(harness.queue.invalidEnqueueQueue.value, LogicValue.one);
    harness.enqueue.valid.inject(0);

    harness.dequeueRequest
      ..valid.inject(1)
      ..data.inject(3);
    await Simulator.tick();
    expect(harness.dequeueRequest.ready.value, LogicValue.zero);
    expect(harness.queue.invalidDequeueQueue.value, LogicValue.one);
    harness.dequeueRequest.data.inject(2);
    await Simulator.tick();
    expect(harness.queue.dequeueEmpty.value, LogicValue.one);
    harness.dequeueRequest.valid.inject(0);

    await harness.add(0, 0xbb);
    harness.enqueue
      ..valid.inject(1)
      ..data.pool.inject(1)
      ..data.data.inject(0xcc);
    await Simulator.tick();
    expect(harness.enqueue.ready.value, LogicValue.zero);
    expect(harness.queue.capacityExhausted.value, LogicValue.one);
    harness.enqueue.valid.inject(0);

    harness.flush.inject(1);
    await harness.clk.nextPosedge;
    harness.flush.inject(0);
    expect(harness.queue.empty.value, LogicValue.one);
    expect(harness.queue.occupancy.value.toInt(), 0);
    expect(harness.queue.nonEmptyQueues.value.toInt(), 0);
    expect(harness.dequeueResponse.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });
}
