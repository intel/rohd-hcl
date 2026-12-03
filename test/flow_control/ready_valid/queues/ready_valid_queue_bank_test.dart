// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_queue_bank_test.dart
// Tests independently readable private ready/valid queues.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('routes tagged enqueues into independently readable queues', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final flush = Logic();
    final enqueue = ReadyAndValidInterface<PoolRequest<Logic>>(
      PoolRequest(Logic(width: 8), poolCount: 3),
    );
    final downstreams = [
      for (var queue = 0; queue < 3; queue++)
        ReadyAndValidInterface<Logic>(
          Logic(width: 8, name: 'data_$queue'),
        ),
    ];
    final bank = ReadyValidQueueBank(
      clk: clk,
      reset: reset,
      flush: flush,
      enqueue: enqueue,
      downstreams: downstreams,
      storageDepth: 2,
    );
    await bank.build();
    unawaited(Simulator.run());

    reset.inject(1);
    flush.inject(0);
    enqueue
      ..valid.inject(0)
      ..data.data.inject(0)
      ..data.pool.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    Future<void> enqueueItem(int queue, int data) async {
      enqueue
        ..valid.inject(1)
        ..data.pool.inject(queue)
        ..data.data.inject(data);
      await Simulator.tick();
      expect(enqueue.ready.value, LogicValue.one);
      await clk.nextPosedge;
      enqueue.valid.inject(0);
    }

    await enqueueItem(2, 0xc2);
    await enqueueItem(0, 0xa0);
    await enqueueItem(2, 0xd2);
    await clk.nextPosedge;
    await clk.nextNegedge;

    expect(bank.nonEmptyQueues.value.toInt(), 5);
    expect(bank.occupancy.value.toInt(), 3);
    expect(bank.queueOccupancies.map((count) => count.value.toInt()),
        orderedEquals([1, 0, 2]));
    expect(downstreams[0].data.value.toInt(), 0xa0);
    expect(downstreams[2].data.value.toInt(), 0xc2);

    downstreams[2].ready.inject(1);
    await Simulator.tick();
    expect(bank.dequeueAccepted.value.toInt(), 4);
    await clk.nextPosedge;
    downstreams[2].ready.inject(0);
    await clk.nextNegedge;
    expect(downstreams[2].data.value.toInt(), 0xd2);
    expect(downstreams[0].data.value.toInt(), 0xa0);
    await Simulator.endSimulation();
  });

  test('a full private queue does not block another selected queue', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final enqueue = ReadyAndValidInterface<PoolRequest<Logic>>(
      PoolRequest(Logic(width: 8), poolCount: 2),
    );
    final downstreams = [
      for (var queue = 0; queue < 2; queue++)
        ReadyAndValidInterface<Logic>(
          Logic(width: 8, name: 'data_$queue'),
        ),
    ];
    final bank = ReadyValidQueueBank(
      clk: clk,
      reset: reset,
      enqueue: enqueue,
      downstreams: downstreams,
      storageDepth: 1,
      outputBufferDepth: 0,
    );
    await bank.build();
    unawaited(Simulator.run());

    reset.inject(1);
    enqueue
      ..valid.inject(0)
      ..data.data.inject(0)
      ..data.pool.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    enqueue
      ..valid.inject(1)
      ..data.pool.inject(0)
      ..data.data.inject(0x10);
    await clk.nextPosedge;
    await Simulator.tick();
    expect(bank.fullQueues.value.toInt(), 1);
    expect(enqueue.ready.value, LogicValue.zero);
    expect(bank.enqueueBlocked.value, LogicValue.one);

    enqueue
      ..data.pool.inject(1)
      ..data.data.inject(0x21);
    await Simulator.tick();
    expect(enqueue.ready.value, LogicValue.one);
    await clk.nextPosedge;
    enqueue.valid.inject(0);
    expect(bank.full.value, LogicValue.one);
    expect(bank.occupancy.value.toInt(), 2);
    await Simulator.endSimulation();
  });

  test('diagnoses invalid queue identities and flushes every queue', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final flush = Logic();
    final enqueue = ReadyAndValidInterface<PoolRequest<Logic>>(
      PoolRequest(Logic(width: 8), poolCount: 3),
    );
    final downstreams = [
      for (var queue = 0; queue < 3; queue++)
        ReadyAndValidInterface<Logic>(
          Logic(width: 8, name: 'data_$queue'),
        ),
    ];
    final bank = ReadyValidQueueBank(
      clk: clk,
      reset: reset,
      flush: flush,
      enqueue: enqueue,
      downstreams: downstreams,
      storageDepth: 2,
    );
    await bank.build();
    unawaited(Simulator.run());

    reset.inject(1);
    flush.inject(0);
    enqueue
      ..valid.inject(0)
      ..data.data.inject(0)
      ..data.pool.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    enqueue
      ..valid.inject(1)
      ..data.pool.inject(3)
      ..data.data.inject(0xff);
    await Simulator.tick();
    expect(enqueue.ready.value, LogicValue.zero);
    expect(bank.invalidEnqueueQueue.value, LogicValue.one);

    enqueue.data.pool.inject(1);
    await clk.nextPosedge;
    enqueue.valid.inject(0);
    expect(bank.empty.value, LogicValue.zero);

    flush.inject(1);
    await clk.nextPosedge;
    flush.inject(0);
    expect(bank.empty.value, LogicValue.one);
    expect(bank.occupancy.value.toInt(), 0);
    expect(bank.nonEmptyQueues.value.toInt(), 0);
    await Simulator.endSimulation();
  });
}
