// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_cached_head_shared_multi_queue_test.dart
// Tests shared-capacity queues with parallel cached heads.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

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

class _Harness {
  final Logic clk;
  final Logic reset;
  final Logic flush;
  final ReadyValidInterface<PoolRequest<Logic>> enqueue;
  final ReadyValidInterface<Logic> dequeueRequest;
  late final ReadyValidCachedHeadSharedMultiQueue<Logic> queue;

  _Harness({int queueCount = 3, int capacity = 4})
      : clk = SimpleClockGenerator(10).clk,
        reset = Logic(),
        flush = Logic(),
        enqueue = ReadyAndValidInterface(
          PoolRequest(
            Logic(width: 8, name: 'cachedHeadData'),
            poolCount: queueCount,
          ),
        ),
        dequeueRequest = ReadyAndValidInterface(
          Logic(name: 'selectedQueue', width: max(1, queueCount.log2Ceil)),
        ) {
    queue = ReadyValidCachedHeadSharedMultiQueue(
      clk: clk,
      reset: reset,
      flush: flush,
      enqueue: enqueue,
      dequeueRequest: dequeueRequest,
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
}

void main() {
  tearDown(Simulator.reset);

  test('exposes every queue head without consuming unselected queues',
      () async {
    final harness = _Harness();
    await harness.start();

    await harness.add(0, 0x10);
    await harness.add(1, 0x20);
    await harness.add(0, 0x11);

    expect(harness.queue.headAvailableQueues.value.toInt(), 0x3);
    expect(harness.queue.queueHeads[0].value.toInt(), 0x10);
    expect(harness.queue.queueHeads[1].value.toInt(), 0x20);
    expect(harness.queue.queueOccupancies.map((count) => count.value.toInt()),
        [2, 1, 0]);

    await harness.clk.nextPosedge;
    expect(harness.queue.queueHeads[0].value.toInt(), 0x10,
        reason: 'A cached head must remain stable without a dequeue commit.');
    expect(harness.queue.queueHeads[1].value.toInt(), 0x20);

    await harness.remove(1);
    expect(harness.queue.headAvailableQueues.value.toInt(), 0x1);
    expect(harness.queue.queueHeads[0].value.toInt(), 0x10);

    await harness.remove(0);
    expect(harness.queue.queueHeads[0].value.toInt(), 0x11);
    expect(harness.queue.headAvailableQueues.value.toInt(), 0x1);
    await Simulator.endSimulation();
  });

  test('reuses a released slot while full across independent queues', () async {
    final harness = _Harness(queueCount: 2, capacity: 2);
    await harness.start();
    await harness.add(0, 0x30);
    await harness.add(0, 0x31);
    expect(harness.queue.full.value, LogicValue.one);

    harness.dequeueRequest
      ..valid.inject(1)
      ..data.inject(0);
    harness.enqueue
      ..valid.inject(1)
      ..data.pool.inject(1)
      ..data.data.inject(0x40);
    await Simulator.tick();
    expect(harness.dequeueRequest.ready.value, LogicValue.one);
    expect(harness.enqueue.ready.value, LogicValue.one,
        reason: 'The released head slot must be available to enqueue.');
    await harness.clk.nextPosedge;
    harness.dequeueRequest.valid.inject(0);
    harness.enqueue.valid.inject(0);

    expect(harness.queue.queueHeads[0].value.toInt(), 0x31);
    expect(harness.queue.queueHeads[1].value.toInt(), 0x40);
    expect(harness.queue.headAvailableQueues.value.toInt(), 0x3);
    expect(harness.queue.occupancy.value.toInt(), 2);
    await Simulator.endSimulation();
  });

  test('bypasses a two-entry same-queue dequeue and append collision',
      () async {
    final harness = _Harness(queueCount: 1, capacity: 3);
    await harness.start();
    await harness.add(0, 0x50);
    await harness.add(0, 0x51);

    harness.dequeueRequest
      ..valid.inject(1)
      ..data.inject(0);
    harness.enqueue
      ..valid.inject(1)
      ..data.pool.inject(0)
      ..data.data.inject(0x52);
    await Simulator.tick();
    expect(harness.dequeueRequest.ready.value, LogicValue.one);
    expect(harness.enqueue.ready.value, LogicValue.one);
    await harness.clk.nextPosedge;
    harness.dequeueRequest.valid.inject(0);
    harness.enqueue.valid.inject(0);

    expect(harness.queue.queueHeads.single.value.toInt(), 0x51);
    expect(harness.queue.queueOccupancies.single.value.toInt(), 2);
    await harness.remove(0);
    expect(harness.queue.queueHeads.single.value.toInt(), 0x52,
        reason: 'The promoted old tail must point to the appended slot.');
    await Simulator.endSimulation();
  });

  test('directly replaces a single same-queue head', () async {
    final harness = _Harness(queueCount: 1, capacity: 1);
    await harness.start();
    await harness.add(0, 0x60);

    harness.dequeueRequest
      ..valid.inject(1)
      ..data.inject(0);
    harness.enqueue
      ..valid.inject(1)
      ..data.pool.inject(0)
      ..data.data.inject(0x61);
    await Simulator.tick();
    expect(harness.dequeueRequest.ready.value, LogicValue.one);
    expect(harness.enqueue.ready.value, LogicValue.one);
    await harness.clk.nextPosedge;
    harness.dequeueRequest.valid.inject(0);
    harness.enqueue.valid.inject(0);

    expect(harness.queue.queueHeads.single.value.toInt(), 0x61);
    expect(harness.queue.queueOccupancies.single.value.toInt(), 1);
    expect(harness.queue.full.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('reports invalid or empty selections and flushes every head', () async {
    final harness = _Harness(capacity: 2);
    await harness.start();

    harness.dequeueRequest
      ..valid.inject(1)
      ..data.inject(2);
    await Simulator.tick();
    expect(harness.dequeueRequest.ready.value, LogicValue.zero);
    expect(harness.queue.dequeueEmpty.value, LogicValue.one);

    harness.dequeueRequest.data.inject(3);
    await Simulator.tick();
    expect(harness.queue.invalidDequeueQueue.value, LogicValue.one);
    harness.dequeueRequest.valid.inject(0);

    await harness.add(0, 0x70);
    await harness.add(1, 0x71);
    harness.flush.inject(1);
    harness.enqueue
      ..valid.inject(1)
      ..data.pool.inject(1)
      ..data.data.inject(0x72);
    harness.dequeueRequest
      ..valid.inject(1)
      ..data.inject(0);
    await Simulator.tick();
    expect(harness.enqueue.ready.value, LogicValue.zero);
    expect(harness.dequeueRequest.ready.value, LogicValue.zero);
    expect(harness.queue.headAvailableQueues.value.toInt(), 0);
    expect(harness.queue.dequeueAcceptedQueues.value.toInt(), 0);
    await harness.clk.nextPosedge;
    harness.flush.inject(0);

    expect(harness.queue.empty.value, LogicValue.one);
    expect(harness.queue.nonEmptyQueues.value.toInt(), 0);
    expect(harness.queue.headAvailableQueues.value.toInt(), 0);
    expect(harness.queue.headRefillPendingQueues.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('preserves structured payloads for non-network schedulers', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final enqueue = ReadyAndValidInterface<PoolRequest<_WorkItem>>(
      PoolRequest(_WorkItem(), poolCount: 2),
    );
    final dequeueRequest = ReadyAndValidInterface(Logic(name: 'selectedQueue'));
    final queue = ReadyValidCachedHeadSharedMultiQueue<_WorkItem>(
      clk: clk,
      reset: reset,
      enqueue: enqueue,
      dequeueRequest: dequeueRequest,
      queueCount: 2,
      capacity: 3,
    );
    await queue.build();
    unawaited(Simulator.run());
    reset.inject(1);
    enqueue
      ..valid.inject(0)
      ..data.pool.inject(0)
      ..data.data.kind.inject(0)
      ..data.data.payload.inject(0);
    dequeueRequest
      ..valid.inject(0)
      ..data.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    enqueue
      ..valid.inject(1)
      ..data.pool.inject(1)
      ..data.data.kind.inject(2)
      ..data.data.payload.inject(0x155);
    await Simulator.tick();
    expect(enqueue.ready.value, LogicValue.one);
    await clk.nextPosedge;
    enqueue.valid.inject(0);

    expect(queue.headAvailableQueues.value.toInt(), 0x2);
    expect(queue.queueHeads[1].kind.value.toInt(), 2);
    expect(queue.queueHeads[1].payload.value.toInt(), 0x155);
    await Simulator.endSimulation();
  });

  test(
    'uncertain dequeue selection preserves diagnostic uncertainty',
    () async {
      final harness = _Harness(queueCount: 2, capacity: 2);
      await harness.start();
      await harness.add(0, 0x42);
      harness.dequeueRequest
        ..valid.inject(1)
        ..data.inject(LogicValue.x);
      await Simulator.tick();
      expect(harness.queue.dequeueHeadUnavailable.value, LogicValue.x);
      await Simulator.endSimulation();
    },
  );

  test('action core replaces a full typed queue without ready/valid', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final flush = Logic();
    final enqueue = Logic();
    final data = PoolRequest(_WorkItem(), poolCount: 2);
    final dequeue = Logic();
    final selected = Logic();
    final queue = CachedHeadSharedMultiQueueCore(
      clk: clk,
      reset: reset,
      flush: flush,
      enqueue: enqueue,
      enqueueData: data,
      dequeue: dequeue,
      dequeueQueue: selected,
      queueCount: 2,
      capacity: 1,
    );
    await queue.build();
    unawaited(Simulator.run());
    reset.inject(1);
    flush.inject(0);
    enqueue.inject(0);
    dequeue.inject(0);
    selected.inject(0);
    data.pool.inject(0);
    data.data.kind.inject(1);
    data.data.payload.inject(0x123);
    await clk.nextPosedge;
    reset.inject(0);
    enqueue.inject(1);
    await clk.nextPosedge;
    enqueue.inject(0);
    await Simulator.tick();
    expect(queue.full.value, LogicValue.one);
    expect(queue.queueHeads[0].kind.value.toInt(), 1);
    expect(queue.queueHeads[0].payload.value.toInt(), 0x123);

    dequeue.inject(1);
    enqueue.inject(1);
    data.pool.inject(1);
    data.data.kind.inject(2);
    data.data.payload.inject(0x155);
    await Simulator.tick();
    expect(queue.canDequeue.value, LogicValue.one);
    expect(queue.canEnqueue.value, LogicValue.one);
    expect(queue.dequeueAcceptedQueues.value.toInt(), 1);
    await clk.nextPosedge;
    enqueue.inject(0);
    dequeue.inject(0);
    await Simulator.tick();
    expect(queue.headAvailableQueues.value.toInt(), 2);
    expect(queue.queueHeads[1].kind.value.toInt(), 2);
    expect(queue.queueHeads[1].payload.value.toInt(), 0x155);
    flush.inject(1);
    await Simulator.tick();
    expect(queue.headAvailableQueues.value.toInt(), 0);
    await clk.nextPosedge;
    flush.inject(0);
    await Simulator.tick();
    expect(queue.empty.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('matches independent queues under randomized concurrent traffic',
      () async {
    const queueCount = 3;
    const capacity = 5;
    final harness = _Harness(capacity: capacity);
    final model = List.generate(queueCount, (_) => Queue<int>());
    final random = Random(7);
    await harness.start();

    for (var cycle = 0; cycle < 150; cycle++) {
      final enqueueValid = random.nextBool();
      final dequeueValid = random.nextBool();
      final enqueueQueue = random.nextInt(queueCount);
      final dequeueQueue = random.nextInt(queueCount);
      final enqueueData = cycle + 1;
      harness.enqueue
        ..valid.inject(enqueueValid ? 1 : 0)
        ..data.pool.inject(enqueueQueue)
        ..data.data.inject(enqueueData);
      harness.dequeueRequest
        ..valid.inject(dequeueValid ? 1 : 0)
        ..data.inject(dequeueQueue);
      await Simulator.tick();

      final dequeueAccepted = dequeueValid && model[dequeueQueue].isNotEmpty;
      final occupancy = model.fold(0, (total, queue) => total + queue.length);
      final enqueueAccepted =
          enqueueValid && (occupancy < capacity || dequeueAccepted);
      expect(
        harness.dequeueRequest.ready.value,
        model[dequeueQueue].isNotEmpty ? LogicValue.one : LogicValue.zero,
        reason: 'Unexpected dequeue readiness at cycle $cycle.',
      );
      expect(
        harness.enqueue.ready.value,
        (occupancy < capacity || dequeueAccepted)
            ? LogicValue.one
            : LogicValue.zero,
        reason: 'Unexpected enqueue readiness at cycle $cycle.',
      );

      if (dequeueAccepted) {
        model[dequeueQueue].removeFirst();
      }
      if (enqueueAccepted) {
        model[enqueueQueue].addLast(enqueueData);
      }
      await harness.clk.nextPosedge;

      expect(
        harness.queue.queueOccupancies
            .map((count) => count.value.toInt())
            .toList(),
        model.map((queue) => queue.length).toList(),
        reason: 'Occupancy mismatch after cycle $cycle.',
      );
      for (var queue = 0; queue < queueCount; queue++) {
        final expectedAvailable = model[queue].isNotEmpty;
        expect(
          harness.queue.headAvailableQueues.value[queue],
          expectedAvailable ? LogicValue.one : LogicValue.zero,
          reason:
              'Head availability mismatch for queue $queue at cycle $cycle.',
        );
        if (expectedAvailable) {
          expect(
            harness.queue.queueHeads[queue].value.toInt(),
            model[queue].first,
            reason: 'Head mismatch for queue $queue at cycle $cycle.',
          );
        }
      }
    }

    await Simulator.endSimulation();
  });
}
