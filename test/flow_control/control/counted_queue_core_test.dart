// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// counted_queue_core_test.dart
// Tests for the protocol-neutral counted queue core.
//
// 2026 December 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

CompactedLanes<Logic> _lanes(String name, {int laneCount = 2}) =>
    CompactedLanes<Logic>(
      TypedLogicArray<Logic, LogicValue>(
        [laneCount],
        ({name}) => Logic(name: name, width: 8),
        name: name,
      ),
      countWidth: widthFor(laneCount + 1),
      name: name,
    );

class _Bench {
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic();
  final Logic enqueue = Logic();
  final CompactedLanes<Logic> data = _lanes('data');
  final Logic dequeue = Logic();
  final Logic dequeueCount = Logic(width: 2);
  late final CountedQueue<Logic> queue;

  _Bench({required int capacity}) {
    queue = CountedQueue<Logic>(
      clk: clk,
      reset: reset,
      enqueue: enqueue,
      enqueueData: data,
      dequeue: dequeue,
      dequeueCount: dequeueCount,
      capacity: capacity,
    );
  }

  Future<void> start() async {
    await queue.build();
    unawaited(Simulator.run());
    reset.inject(1);
    enqueue.inject(0);
    dequeue.inject(0);
    dequeueCount.inject(1);
    offer([0, 0], count: 0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    reset.inject(0);
  }

  void offer(List<int> values, {required int count}) {
    for (var lane = 0; lane < values.length; lane++) {
      data.lanes.arrayElements[lane].put(values[lane]);
    }
    data.validCount.put(count);
    data.consumedMask.put((1 << count) - 1);
  }

  /// Drives one cycle of actions and returns to the next negative edge.
  Future<void> step({bool push = false, bool pop = false}) async {
    enqueue.inject(push ? 1 : 0);
    dequeue.inject(pop ? 1 : 0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    enqueue.inject(0);
    dequeue.inject(0);
  }

  List<int> get head => [
        for (var lane = 0; lane < queue.head.validCount.value.toInt(); lane++)
          queue.head.lanes.arrayElements[lane].value.toInt(),
      ];
}

void main() {
  tearDown(Simulator.reset);

  test('ignores actions offered while their conditions are low', () async {
    final bench = _Bench(capacity: 3);
    await bench.start();

    // An empty queue offers no head, so a dequeue removes nothing.
    expect(bench.queue.headValid.value, LogicValue.zero);
    await bench.step(pop: true);
    expect(bench.queue.occupancy.value.toInt(), 0);

    bench.offer([1, 2], count: 2);
    await bench.step(push: true);
    expect(bench.head, [1, 2]);

    // Two lanes do not fit in the one remaining slot.
    bench.offer([3, 4], count: 2);
    expect(bench.queue.canEnqueue.value, LogicValue.zero);
    await bench.step(push: true);
    expect(bench.queue.occupancy.value.toInt(), 2);
    expect(bench.head, [1, 2]);

    await Simulator.endSimulation();
  });

  test('a same-cycle dequeue funds an enqueue while full', () async {
    final bench = _Bench(capacity: 3);
    await bench.start();
    bench.offer([1, 2], count: 2);
    await bench.step(push: true);
    bench.offer([3, 0], count: 1);
    await bench.step(push: true);
    expect(bench.queue.full.value, LogicValue.one);

    bench.offer([4, 5], count: 2);
    expect(bench.queue.canEnqueue.value, LogicValue.zero);
    bench.dequeueCount.put(2);
    bench.dequeue.put(1);
    expect(bench.queue.canEnqueue.value, LogicValue.one);
    expect(bench.queue.acceptedDequeueCount.value.toInt(), 2);
    await bench.step(push: true, pop: true);

    expect(bench.queue.full.value, LogicValue.one);
    expect(bench.head, [3, 4]);
    bench.dequeueCount.inject(2);
    await bench.step(pop: true);
    expect(bench.head, [5]);

    await Simulator.endSimulation();
  });

  test('a retained head is not enlarged by a later enqueue', () async {
    final bench = _Bench(capacity: 4);
    await bench.start();
    bench.offer([1, 0], count: 1);
    await bench.step(push: true);
    expect(bench.head, [1]);

    // The parent retains the one-lane offer for a cycle while enqueuing.
    bench.offer([2, 0], count: 1);
    await bench.step(push: true);
    expect(bench.queue.occupancy.value.toInt(), 2);
    expect(bench.head, [1]);

    await bench.step(pop: true);
    expect(bench.head, [2]);

    await Simulator.endSimulation();
  });

  test('builds beneath a parent-owned hardware boundary', () async {
    final harness = _CountedQueueHarness();
    await harness.build();

    final core = harness.subModules.whereType<CountedQueue<Logic>>().single;
    expect(
      core.inputs.keys,
      containsAll(['enqueue', 'enqueueData', 'dequeue', 'dequeueCount']),
    );
    expect(harness.dumpSystemVerilog(), contains('module CountedQueue_L2_C3_'));
  });

  test('rejects a dequeue count too narrow for an offered bundle', () {
    expect(
      () => CountedQueue<Logic>(
        clk: Logic(),
        reset: Logic(),
        enqueue: Logic(),
        enqueueData: _lanes('data'),
        dequeue: Logic(),
        dequeueCount: Logic(),
        capacity: 3,
      ),
      throwsArgumentError,
    );
  });
}

class _CountedQueueHarness extends Module {
  _CountedQueueHarness() : super(definitionName: 'CountedQueueHarness') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final enqueue = addInput('enqueue', Logic());
    final data = addTypedInput('data', _lanes('data'));
    final dequeue = addInput('dequeue', Logic());
    final dequeueCount = addInput('dequeueCount', Logic(width: 2), width: 2);
    final queue = CountedQueue<Logic>(
      clk: clk,
      reset: reset,
      enqueue: enqueue,
      enqueueData: data,
      dequeue: dequeue,
      dequeueCount: dequeueCount,
      capacity: 3,
    );
    addOutput('canEnqueue') <= queue.canEnqueue;
    addOutput('headValid') <= queue.headValid;
    addOutput('head', width: queue.head.width) <= queue.head;
    addOutput('occupancy', width: queue.occupancy.width) <= queue.occupancy;
  }
}
