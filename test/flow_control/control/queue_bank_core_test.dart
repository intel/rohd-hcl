// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// queue_bank_core_test.dart
// Tests for the protocol-neutral bank of private queues.
//
// 2026 December 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Entry extends LogicStructure {
  Logic get tag => elements[0];

  Logic get payload => elements[1];

  _Entry({String? name})
      : super([Logic(name: 'tag', width: 2), Logic(name: 'payload', width: 6)],
            name: name ?? 'entry');

  @override
  _Entry clone({String? name}) => _Entry(name: name);
}

class _Bench<LogicType extends Logic> {
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic();
  final Logic enqueue = Logic();
  late final Logic queueIndex;
  final LogicType data;
  late final Logic dequeue;
  final Logic flush = Logic();
  late final QueueBank<LogicType> bank;

  _Bench(
    this.data, {
    List<int> storageDepths = const [2, 2, 2],
    int outputBufferDepth = 1,
  }) {
    queueIndex = Logic(width: storageDepths.length > 2 ? 2 : 1);
    dequeue = Logic(width: storageDepths.length);
    bank = QueueBank<LogicType>(
      clk: clk,
      reset: reset,
      enqueue: enqueue,
      enqueueQueue: queueIndex,
      enqueueData: data,
      dequeue: dequeue,
      storageDepths: storageDepths,
      outputBufferDepth: outputBufferDepth,
      flush: flush,
    );
  }

  Future<void> start() async {
    await bank.build();
    unawaited(Simulator.run());
    reset.inject(1);
    enqueue.inject(0);
    queueIndex.inject(0);
    data.inject(0);
    dequeue.inject(0);
    flush.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    reset.inject(0);
  }

  /// Drives one cycle of actions and returns to the next negative edge.
  ///
  /// [push] is stored in [queue], and [pop] has one bit for each queue.
  Future<void> step(
      {int? push, int queue = 0, int pop = 0, bool flush = false}) async {
    enqueue.inject(push == null ? 0 : 1);
    queueIndex.inject(queue);
    data.inject(push ?? 0);
    dequeue.inject(pop);
    this.flush.inject(flush ? 1 : 0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    enqueue.inject(0);
    dequeue.inject(0);
    this.flush.inject(0);
  }

  int get occupancy => bank.occupancy.value.toInt();

  List<int> get queueOccupancies =>
      [for (final count in bank.queueOccupancies) count.value.toInt()];
}

void main() {
  tearDown(Simulator.reset);

  test('stores into the selected queue and offers each head independently',
      () async {
    final bench = _Bench(Logic(width: 8));
    expect(bench.bank.queueCount, 3);
    expect(bench.bank.queueIndexWidth, 2);
    expect(bench.bank.capacity, 9);
    await bench.start();
    expect(bench.bank.empty.value, LogicValue.one);
    expect(bench.bank.canEnqueue.value, LogicValue.one);
    expect(bench.bank.headValid.value.toInt(), 0);

    await bench.step(push: 0xc2, queue: 2);
    await bench.step(push: 0xa0);
    await bench.step(push: 0xd2, queue: 2);
    await bench.step();

    expect(bench.bank.nonEmptyQueues.value.toInt(), 5);
    expect(bench.occupancy, 3);
    expect(bench.queueOccupancies, [1, 0, 2]);
    expect(bench.bank.headValid.value.toInt(), 5);
    expect(bench.bank.heads[0].value.toInt(), 0xa0);
    expect(bench.bank.heads[2].value.toInt(), 0xc2);

    // Removing one queue's head leaves another queue's head offered.
    await bench.step(pop: 4);
    expect(bench.queueOccupancies, [1, 0, 1]);
    expect(bench.bank.heads[0].value.toInt(), 0xa0);
    expect(bench.bank.heads[2].value.toInt(), 0xd2);

    // Every queue may remove an entry in the same cycle.
    await bench.step(pop: 5);
    expect(bench.bank.empty.value, LogicValue.one);
    expect(bench.bank.headValid.value.toInt(), 0);

    await Simulator.endSimulation();
  });

  test('ignores actions offered while their conditions are low', () async {
    final bench =
        _Bench(Logic(width: 8), storageDepths: [1, 1, 1], outputBufferDepth: 0);
    await bench.start();

    // No queue offers a head, so no dequeue removes anything.
    await bench.step(pop: 7);
    expect(bench.occupancy, 0);

    // A selection that names no queue stores nothing.
    bench.queueIndex.put(3);
    expect(bench.bank.enqueueQueueValid.value, LogicValue.zero);
    expect(bench.bank.canEnqueue.value, LogicValue.zero);
    await bench.step(push: 0xff, queue: 3);
    expect(bench.bank.empty.value, LogicValue.one);

    // A queue that cannot admit an entry is distinguished from no queue.
    await bench.step(push: 0x10);
    expect(bench.bank.fullQueues.value.toInt(), 1);
    bench.queueIndex.put(0);
    expect(bench.bank.enqueueQueueValid.value, LogicValue.one);
    expect(bench.bank.canEnqueue.value, LogicValue.zero);
    await bench.step(push: 0x11);
    expect(bench.queueOccupancies, [1, 0, 0]);
    expect(bench.bank.heads[0].value.toInt(), 0x10);

    // The full queue does not block admission to another.
    bench.queueIndex.put(1);
    expect(bench.bank.canEnqueue.value, LogicValue.one);
    await bench.step(push: 0x21, queue: 1);
    expect(bench.queueOccupancies, [1, 1, 0]);
    expect(bench.bank.fullQueues.value.toInt(), 3);
    expect(bench.bank.full.value, LogicValue.zero);

    await Simulator.endSimulation();
  });

  test('a one-queue, one-entry bank admits a same-cycle replacement', () async {
    final bench =
        _Bench(Logic(width: 8), storageDepths: [1], outputBufferDepth: 0);
    expect(bench.bank.queueIndexWidth, 1);
    expect(bench.bank.capacity, 1);
    await bench.start();
    await bench.step(push: 0x11);
    expect(bench.bank.full.value, LogicValue.one);
    expect(bench.bank.canEnqueue.value, LogicValue.zero);

    // The one-bit selection can still name a queue that is not configured.
    bench.queueIndex.put(1);
    expect(bench.bank.enqueueQueueValid.value, LogicValue.zero);
    bench.queueIndex.put(0);

    bench.dequeue.put(1);
    expect(bench.bank.canEnqueue.value, LogicValue.one);
    await bench.step(push: 0x22, pop: 1);

    expect(bench.bank.full.value, LogicValue.one);
    expect(bench.bank.heads[0].value.toInt(), 0x22);

    await Simulator.endSimulation();
  });

  test('flush blocks admission and discards every queue', () async {
    final bench = _Bench(Logic(width: 8), storageDepths: [2, 2]);
    await bench.start();
    await bench.step(push: 0x11);
    await bench.step(push: 0x22, queue: 1);
    expect(bench.queueOccupancies, [1, 1]);

    bench.flush.put(1);
    expect(bench.bank.canEnqueue.value, LogicValue.zero);
    await bench.step(push: 0x33, flush: true);
    expect(bench.bank.empty.value, LogicValue.one);
    expect(bench.bank.nonEmptyQueues.value.toInt(), 0);
    expect(bench.bank.headValid.value.toInt(), 0);

    await Simulator.endSimulation();
  });

  test('retains a typed four-state payload in its queue', () async {
    final bench = _Bench(_Entry(), storageDepths: [1, 1]);
    await bench.start();
    final value = LogicValue.ofString('1xz010');
    bench.enqueue.inject(1);
    bench.queueIndex.inject(1);
    bench.data.tag.inject(2);
    bench.data.payload.inject(value);
    await bench.clk.nextPosedge;
    await bench.clk.nextNegedge;
    bench.enqueue.inject(0);
    await bench.clk.nextPosedge;
    await bench.clk.nextNegedge;

    expect(bench.bank.headValid.value.toInt(), 2);
    expect(bench.bank.heads[1].tag.value.toInt(), 2);
    expect(bench.bank.heads[1].payload.value, value);

    await Simulator.endSimulation();
  });

  test('builds beneath a parent-owned hardware boundary', () async {
    final harness = _QueueBankHarness();
    await harness.build();

    final core = harness.subModules.whereType<QueueBank<Logic>>().single;
    expect(core.inputs.keys,
        containsAll(['enqueue', 'enqueueQueue', 'enqueueData', 'dequeue']));
    expect(core.subModules.whereType<StorageQueue<Logic>>(), hasLength(3));
    expect(
      harness.dumpSystemVerilog(),
      contains('module QueueBank_Q3_D2x1x4_L1_B1_SportableRegisters_NoFlush_'),
    );
  });

  test('rejects a bank without queues and mismatched action widths', () {
    QueueBank<Logic> bank({
      List<int> storageDepths = const [2, 2, 2],
      int queueIndexWidth = 2,
      int dequeueWidth = 3,
    }) =>
        QueueBank<Logic>(
          clk: Logic(),
          reset: Logic(),
          enqueue: Logic(),
          enqueueQueue: Logic(width: queueIndexWidth),
          enqueueData: Logic(width: 8),
          dequeue: Logic(width: dequeueWidth),
          storageDepths: storageDepths,
        );
    expect(bank, returnsNormally);
    expect(() => bank(storageDepths: []), throwsArgumentError);
    expect(() => bank(storageDepths: [2, 0, 2]), throwsArgumentError);
    expect(() => bank(queueIndexWidth: 3), throwsArgumentError);
    expect(() => bank(dequeueWidth: 2), throwsArgumentError);

    final binding = readyValidPortableStorageQueueImplementation<Logic>()
        .resolve(ReadyValidStorageQueueRequest(
            dataWidth: 4, depth: 2, requestedOutputLatency: 1));
    expect(
      () => QueueBank<Logic>.fromBindings(
        clk: Logic(),
        reset: Logic(),
        enqueue: Logic(),
        enqueueQueue: Logic(),
        enqueueData: Logic(width: 8),
        dequeue: Logic(),
        storageBindings: [binding],
      ),
      throwsArgumentError,
    );
  });
}

class _QueueBankHarness extends Module {
  _QueueBankHarness() : super(definitionName: 'QueueBankHarness') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final enqueue = addInput('enqueue', Logic());
    final queue = addInput('queue', Logic(width: 2), width: 2);
    final data = addInput('data', Logic(width: 8), width: 8);
    final dequeue = addInput('dequeue', Logic(width: 3), width: 3);
    final bank = QueueBank<Logic>(
      clk: clk,
      reset: reset,
      enqueue: enqueue,
      enqueueQueue: queue,
      enqueueData: data,
      dequeue: dequeue,
      storageDepths: [2, 1, 4],
    );
    addOutput('canEnqueue') <= bank.canEnqueue;
    addOutput('headValid', width: 3) <= bank.headValid;
    for (var index = 0; index < bank.queueCount; index++) {
      addOutput('head$index', width: 8) <= bank.heads[index];
    }
    addOutput('occupancy', width: bank.occupancy.width) <= bank.occupancy;
  }
}
