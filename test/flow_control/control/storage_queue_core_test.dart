// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// storage_queue_core_test.dart
// Tests for the protocol-neutral queue core with late-bound storage.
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

class _Bench {
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic();
  final Logic enqueue = Logic();
  final Logic data = Logic(width: 8);
  final Logic dequeue = Logic();
  final Logic flush = Logic();
  late final StorageQueue<Logic> queue;

  _Bench({
    int storageDepth = 2,
    int outputBufferDepth = 1,
    ReadyValidStorageQueueFunctor<Logic>? storageImplementation,
  }) {
    queue = StorageQueue<Logic>(
      clk: clk,
      reset: reset,
      enqueue: enqueue,
      enqueueData: data,
      dequeue: dequeue,
      storageDepth: storageDepth,
      outputBufferDepth: outputBufferDepth,
      storageImplementation: storageImplementation,
      flush: flush,
    );
  }

  Future<void> start() async {
    await queue.build();
    unawaited(Simulator.run());
    reset.inject(1);
    enqueue.inject(0);
    dequeue.inject(0);
    flush.inject(0);
    data.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    reset.inject(0);
  }

  /// Drives one cycle of actions and returns to the next negative edge.
  Future<void> step({int? push, bool pop = false, bool flush = false}) async {
    enqueue.inject(push == null ? 0 : 1);
    data.inject(push ?? 0);
    dequeue.inject(pop ? 1 : 0);
    this.flush.inject(flush ? 1 : 0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    enqueue.inject(0);
    dequeue.inject(0);
    this.flush.inject(0);
  }

  int get occupancy => queue.occupancy.value.toInt();

  /// Removes every retained entry, returning them in the order offered.
  Future<List<int>> drain() async {
    final entries = <int>[];
    for (var cycle = 0; cycle < 20 && occupancy > 0; cycle++) {
      final offered = queue.headValid.value.toBool();
      if (offered) {
        entries.add(queue.head.value.toInt());
      }
      await step(pop: offered);
    }
    return entries;
  }
}

void main() {
  tearDown(Simulator.reset);

  test('offers entries in order after the resolved latency', () async {
    final bench = _Bench(storageDepth: 1);
    expect(bench.queue.capacity, 2);
    expect(bench.queue.minimumOutputLatency, 2);
    await bench.start();
    expect(bench.queue.empty.value, LogicValue.one);
    expect(bench.queue.canEnqueue.value, LogicValue.one);
    expect(bench.queue.headValid.value, LogicValue.zero);

    await bench.step(push: 0x11);
    expect(bench.occupancy, 1);
    expect(bench.queue.headValid.value, LogicValue.zero);

    await bench.step(push: 0x22);
    expect(bench.occupancy, 2);
    expect(bench.queue.headValid.value, LogicValue.one);
    expect(bench.queue.head.value.toInt(), 0x11);

    // An offered head is held until it is dequeued.
    await bench.step();
    expect(bench.queue.head.value.toInt(), 0x11);

    await bench.step(pop: true);
    expect(bench.occupancy, 1);
    expect(bench.queue.head.value.toInt(), 0x22);
    await bench.step(pop: true);
    expect(bench.queue.empty.value, LogicValue.one);
    expect(bench.queue.headValid.value, LogicValue.zero);

    await Simulator.endSimulation();
  });

  test('ignores actions offered while their conditions are low', () async {
    final bench = _Bench();
    await bench.start();

    // An empty queue offers no head, so a dequeue removes nothing.
    await bench.step(pop: true);
    expect(bench.occupancy, 0);

    for (final value in [0x11, 0x22, 0x33]) {
      await bench.step(push: value);
    }
    expect(bench.queue.full.value, LogicValue.one);
    expect(bench.queue.almostFull.value, LogicValue.one);
    expect(bench.queue.canEnqueue.value, LogicValue.zero);

    await bench.step(push: 0x44);
    expect(bench.occupancy, 3);
    expect(await bench.drain(), [0x11, 0x22, 0x33]);

    await Simulator.endSimulation();
  });

  test('a one-entry queue admits a replacement for a same-cycle dequeue',
      () async {
    final bench = _Bench(storageDepth: 1, outputBufferDepth: 0);
    expect(bench.queue.capacity, 1);
    await bench.start();
    await bench.step(push: 0x11);
    expect(bench.queue.full.value, LogicValue.one);
    expect(bench.queue.head.value.toInt(), 0x11);
    expect(bench.queue.canEnqueue.value, LogicValue.zero);

    bench.dequeue.put(1);
    expect(bench.queue.canEnqueue.value, LogicValue.one);
    await bench.step(push: 0x22, pop: true);

    expect(bench.queue.full.value, LogicValue.one);
    expect(bench.queue.head.value.toInt(), 0x22);

    await Simulator.endSimulation();
  });

  test('flush blocks admission and discards every retained entry', () async {
    final bench = _Bench();
    await bench.start();
    await bench.step(push: 0x11);
    await bench.step(push: 0x22);
    expect(bench.occupancy, 2);

    bench.flush.put(1);
    expect(bench.queue.canEnqueue.value, LogicValue.zero);
    await bench.step(push: 0x33, flush: true);
    expect(bench.queue.empty.value, LogicValue.one);
    expect(bench.queue.headValid.value, LogicValue.zero);

    await bench.step(push: 0x44);
    expect(await bench.drain(), [0x44]);

    await Simulator.endSimulation();
  });

  test('synchronous-memory storage keeps order through its response slot',
      () async {
    final bench = _Bench(
      outputBufferDepth: 0,
      storageImplementation:
          readyValidSynchronousMemoryStorageQueueImplementation(
        memoryFunctor: synchronousRegisterFileFunctor,
        readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
      ),
    );
    expect(bench.queue.capacity, 3);
    expect(bench.queue.minimumOutputLatency, 2);
    await bench.start();

    for (final value in [0x11, 0x22, 0x33]) {
      for (var cycle = 0;
          cycle < 5 && !bench.queue.canEnqueue.value.toBool();
          cycle++) {
        await bench.step();
      }
      await bench.step(push: value);
    }
    expect(bench.queue.full.value, LogicValue.one);
    expect(bench.queue.canEnqueue.value, LogicValue.zero);
    expect(await bench.drain(), [0x11, 0x22, 0x33]);

    await Simulator.endSimulation();
  });

  test('retains a typed four-state payload', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final enqueue = Logic();
    final data = _Entry();
    final queue = StorageQueue<_Entry>(
      clk: clk,
      reset: reset,
      enqueue: enqueue,
      enqueueData: data,
      dequeue: Const(0),
      storageDepth: 1,
    );
    await queue.build();
    unawaited(Simulator.run());
    reset.inject(1);
    enqueue.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    reset.inject(0);
    final value = LogicValue.ofString('1xz010');
    data.tag.inject(2);
    data.payload.inject(value);
    enqueue.inject(1);
    await clk.nextPosedge;
    await clk.nextNegedge;
    enqueue.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;

    expect(queue.headValid.value, LogicValue.one);
    expect(queue.head.tag.value.toInt(), 2);
    expect(queue.head.payload.value, value);

    await Simulator.endSimulation();
  });

  test('builds beneath a parent-owned hardware boundary', () async {
    final harness = _StorageQueueHarness();
    await harness.build();

    final core = harness.subModules.whereType<StorageQueue<Logic>>().single;
    expect(
        core.inputs.keys, containsAll(['enqueue', 'enqueueData', 'dequeue']));
    expect(
      harness.dumpSystemVerilog(),
      contains('module StorageQueue_D2_L1_B1_SportableRegisters_AF3_AE0_'),
    );
  });

  test('rejects a watermark beyond capacity and a mismatched binding', () {
    StorageQueue<Logic> queue({int? almostFullThreshold}) =>
        StorageQueue<Logic>(
          clk: Logic(),
          reset: Logic(),
          enqueue: Logic(),
          enqueueData: Logic(width: 8),
          dequeue: Logic(),
          storageDepth: 2,
          almostFullThreshold: almostFullThreshold,
        );
    expect(() => queue(almostFullThreshold: 3), returnsNormally);
    expect(() => queue(almostFullThreshold: 4), throwsArgumentError);

    final binding = readyValidPortableStorageQueueImplementation<Logic>()
        .resolve(ReadyValidStorageQueueRequest(
            dataWidth: 4, depth: 2, requestedOutputLatency: 1));
    expect(
      () => StorageQueue<Logic>.fromBinding(
        clk: Logic(),
        reset: Logic(),
        enqueue: Logic(),
        enqueueData: Logic(width: 8),
        dequeue: Logic(),
        storageBinding: binding,
      ),
      throwsArgumentError,
    );
  });
}

class _StorageQueueHarness extends Module {
  _StorageQueueHarness() : super(definitionName: 'StorageQueueHarness') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final enqueue = addInput('enqueue', Logic());
    final data = addInput('data', Logic(width: 8), width: 8);
    final dequeue = addInput('dequeue', Logic());
    final queue = StorageQueue<Logic>(
      clk: clk,
      reset: reset,
      enqueue: enqueue,
      enqueueData: data,
      dequeue: dequeue,
      storageDepth: 2,
    );
    addOutput('canEnqueue') <= queue.canEnqueue;
    addOutput('headValid') <= queue.headValid;
    addOutput('head', width: queue.head.width) <= queue.head;
    addOutput('occupancy', width: queue.occupancy.width) <= queue.occupancy;
  }
}
