// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_counted_queue_test.dart
// Tests ordered variable-width queue operations.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

CompactedLanes<Logic> _countedLanes(String name, {int laneCount = 3}) =>
    CompactedLanes<Logic>(
      TypedLogicArray<Logic, LogicValue>(
        [laneCount],
        ({name}) => Logic(name: name, width: 8),
        name: name,
      ),
      countWidth: widthFor(laneCount + 2),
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
  late final ReadyValidCountedQueue<Logic> queue;

  _Harness({
    int laneCount = 3,
    int capacity = 5,
    CountedQueueBankingTopology? bankingTopology,
  }) {
    upstream = ReadyAndValidInterface(
      _countedLanes('input', laneCount: laneCount),
    );
    downstream = ReadyAndValidInterface(
      _countedLanes('output', laneCount: laneCount),
    );
    queue = ReadyValidCountedQueue(
      clk: clk,
      reset: reset,
      flush: flush,
      upstream: upstream,
      downstream: downstream,
      dequeueCount: dequeueCount,
      capacity: capacity,
      almostFullThreshold: capacity - 1,
      almostEmptyThreshold: 1,
      bankingTopology: bankingTopology,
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

  void offer(List<int> values, int count) {
    upstream
      ..valid.inject(1)
      ..data.validCount.inject(count);
    for (var lane = 0;
        lane < upstream.data.lanes.arrayElements.length;
        lane++) {
      upstream.data.lanes.arrayElements[lane]
          .inject(lane < values.length ? values[lane] : 0);
    }
  }

  List<int> visibleLanes() => [
        for (final lane in downstream.data.lanes.arrayElements)
          lane.value.toInt(),
      ];
}

void main() {
  tearDown(Simulator.reset);

  test('preserves order through non-power-of-two wrap and full replacement',
      () async {
    final harness = _Harness();
    await harness.start();

    harness.offer([0x10, 0x11], 2);
    await harness.clk.nextPosedge;
    harness.offer([0x20, 0x21, 0x22], 3);
    await harness.clk.nextPosedge;
    harness.upstream.valid.inject(0);
    await Simulator.tick();

    expect(harness.queue.occupancy.value.toInt(), 5);
    expect(harness.queue.full.value, LogicValue.one);
    expect(harness.queue.almostFull.value, LogicValue.one);
    expect(harness.downstream.data.validCount.value.toInt(), 2);
    expect(harness.visibleLanes(), [0x10, 0x11, 0]);

    harness.offer([0x30, 0x31], 2);
    await Simulator.tick();
    expect(harness.upstream.ready.value, LogicValue.zero,
        reason: 'A full queue cannot accept without simultaneous removal.');

    harness.dequeueCount.inject(2);
    harness.downstream.ready.inject(1);
    await Simulator.tick();
    expect(harness.upstream.ready.value, LogicValue.one);
    expect(harness.queue.acceptedEnqueueCount.value.toInt(), 2);
    expect(harness.queue.acceptedDequeueCount.value.toInt(), 2);
    await harness.clk.nextPosedge;
    harness.upstream.valid.inject(0);
    harness.downstream.ready.inject(0);
    await Simulator.tick();

    expect(harness.queue.occupancy.value.toInt(), 5);
    expect(harness.visibleLanes(), [0x20, 0x21, 0x22]);

    harness.dequeueCount.inject(3);
    harness.downstream.ready.inject(1);
    await harness.clk.nextPosedge;
    harness.downstream.ready.inject(0);
    await Simulator.tick();
    expect(harness.queue.occupancy.value.toInt(), 2);
    expect(harness.visibleLanes().take(2), [0x30, 0x31]);
    await Simulator.endSimulation();
  });

  test('banked storage preserves wraparound and full replacement', () async {
    final harness = _Harness(
      bankingTopology: CountedQueueBankingTopology(
        capacity: 5,
        laneCount: 3,
        bankCount: 5,
      ),
    );
    await harness.start();

    harness.offer([0x10, 0x11], 2);
    await harness.clk.nextPosedge;
    harness.offer([0x20, 0x21, 0x22], 3);
    await harness.clk.nextPosedge;

    harness.offer([0x30, 0x31], 2);
    harness.dequeueCount.inject(2);
    harness.downstream.ready.inject(1);
    await Simulator.tick();
    expect(harness.upstream.ready.value, LogicValue.one);
    await harness.clk.nextPosedge;

    harness.upstream.valid.inject(0);
    harness.downstream.ready.inject(0);
    await Simulator.tick();
    expect(harness.queue.occupancy.value.toInt(), 5);
    expect(harness.visibleLanes(), [0x20, 0x21, 0x22]);

    harness.dequeueCount.inject(3);
    harness.downstream.ready.inject(1);
    await harness.clk.nextPosedge;
    harness.downstream.ready.inject(0);
    await Simulator.tick();
    expect(harness.visibleLanes().take(2), [0x30, 0x31]);
    await Simulator.endSimulation();
  });

  test('banked storage retains a stalled partial head during tail writes',
      () async {
    final harness = _Harness(
      capacity: 6,
      bankingTopology: CountedQueueBankingTopology(
        capacity: 6,
        laneCount: 3,
        bankCount: 3,
      ),
    );
    await harness.start();

    harness.offer([0x40, 0x41], 2);
    await harness.clk.nextPosedge;
    harness.downstream.ready.inject(0);
    harness.offer([0x42, 0x43, 0x44], 3);
    await harness.clk.nextPosedge;
    harness.upstream.valid.inject(0);
    await Simulator.tick();

    expect(harness.queue.occupancy.value.toInt(), 5);
    expect(harness.downstream.data.validCount.value.toInt(), 2);
    expect(harness.visibleLanes(), [0x40, 0x41, 0]);
    await Simulator.endSimulation();
  });

  test('rejects mismatched and conflicting bank topologies', () {
    expect(
      () => _Harness(
        bankingTopology: CountedQueueBankingTopology(
          capacity: 6,
          laneCount: 3,
          bankCount: 3,
        ),
      ),
      throwsArgumentError,
    );
    expect(
      () => _Harness(
        bankingTopology: CountedQueueBankingTopology(
          capacity: 5,
          laneCount: 3,
          bankCount: 3,
        ),
      ),
      throwsArgumentError,
    );
  });

  test('reports invalid counts with documented atomic and clamped behavior',
      () async {
    final harness = _Harness();
    await harness.start();

    harness.offer([], 0);
    await Simulator.tick();
    expect(harness.upstream.ready.value, LogicValue.one);
    await harness.clk.nextPosedge;
    expect(harness.queue.invalidEnqueueCount.previousValue, LogicValue.one);
    expect(harness.queue.occupancy.value.toInt(), 0);

    harness.offer([1, 2, 3], 4);
    await harness.clk.nextPosedge;
    expect(harness.queue.invalidEnqueueCount.previousValue, LogicValue.one);
    expect(harness.queue.occupancy.value.toInt(), 0);

    harness.offer([0x40, 0x41, 0x42], 3);
    await harness.clk.nextPosedge;
    harness.upstream.valid.inject(0);

    harness.dequeueCount.inject(0);
    harness.downstream.ready.inject(1);
    await harness.clk.nextPosedge;
    harness.downstream.ready.inject(0);
    expect(harness.queue.invalidDequeueCount.previousValue, LogicValue.one);
    expect(harness.queue.occupancy.value.toInt(), 2);
    expect(harness.visibleLanes().take(2), [0x41, 0x42]);

    harness.dequeueCount.inject(7);
    harness.downstream.ready.inject(1);
    await harness.clk.nextPosedge;
    expect(harness.queue.invalidDequeueCount.previousValue, LogicValue.one);
    expect(harness.queue.acceptedDequeueCount.previousValue!.toInt(), 2);
    expect(harness.queue.empty.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('retains a stable head window while stalled and flushes atomically',
      () async {
    final harness = _Harness();
    await harness.start();

    harness.offer([0x50, 0x51, 0x52], 3);
    await harness.clk.nextPosedge;
    harness.upstream.valid.inject(0);
    harness.downstream.ready.inject(0);
    final initial = harness.visibleLanes();

    harness.offer([0x60, 0x61], 2);
    await Simulator.tick();
    expect(harness.upstream.ready.value, LogicValue.one,
        reason: 'Tail writes may continue behind a full visible head window.');
    await harness.clk.nextPosedge;
    harness.upstream.valid.inject(0);
    expect(harness.downstream.valid.value, LogicValue.one);
    expect(harness.visibleLanes(), initial);
    expect(harness.queue.occupancy.value.toInt(), 5);

    harness.flush.inject(1);
    await Simulator.tick();
    expect(harness.downstream.valid.value, LogicValue.zero);
    expect(harness.upstream.ready.value, LogicValue.zero);
    await harness.clk.nextPosedge;
    harness.flush.inject(0);
    expect(harness.queue.empty.value, LogicValue.one);
    expect(harness.queue.occupancy.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('stalled partial window snapshots while tail enqueue proceeds',
      () async {
    final harness = _Harness();
    await harness.start();

    harness.offer([0x70, 0x71], 2);
    await harness.clk.nextPosedge;
    harness.downstream.ready.inject(0);
    harness.offer([0x72], 1);
    await Simulator.tick();

    expect(harness.downstream.data.validCount.value.toInt(), 2);
    expect(harness.visibleLanes().take(2), [0x70, 0x71]);
    expect(harness.downstream.data.lanes.arrayElements[2].value.toInt(), 0);
    expect(harness.upstream.ready.value, LogicValue.one);
    await harness.clk.nextPosedge;
    harness.upstream.valid.inject(0);
    expect(harness.queue.occupancy.value.toInt(), 3);
    expect(harness.downstream.data.validCount.value.toInt(), 2);
    expect(harness.visibleLanes().take(2), [0x70, 0x71]);
    expect(harness.downstream.data.lanes.arrayElements[2].value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('lane count larger than capacity preserves exact physical capacity',
      () async {
    final harness = _Harness(capacity: 2);
    await harness.start();

    harness.offer([0x80, 0x81], 2);
    await harness.clk.nextPosedge;
    harness.upstream.valid.inject(0);
    await Simulator.tick();
    expect(harness.queue.full.value, LogicValue.one);
    expect(harness.downstream.data.validCount.value.toInt(), 2);
    expect(harness.visibleLanes(), [0x80, 0x81, 0]);

    harness.offer([0x90, 0x91, 0x92], 3);
    await Simulator.tick();
    expect(harness.upstream.ready.value, LogicValue.one,
        reason: 'An oversized bundle is accepted only for diagnostics.');
    await harness.clk.nextPosedge;
    expect(harness.queue.invalidEnqueueCount.previousValue, LogicValue.one);
    expect(harness.queue.occupancy.value.toInt(), 2);
    expect(harness.visibleLanes(), [0x80, 0x81, 0]);
    await Simulator.endSimulation();
  });

  test('preserves typed lane payload structure', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final dequeueCount = Logic(width: 2);
    final upstream = ReadyAndValidInterface(_workItemLanes('workInput'));
    final downstream = ReadyAndValidInterface(_workItemLanes('workOutput'));
    final queue = ReadyValidCountedQueue(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      dequeueCount: dequeueCount,
      capacity: 3,
      bankingTopology: CountedQueueBankingTopology(
        capacity: 3,
        laneCount: 2,
        bankCount: 3,
      ),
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
    await Simulator.tick();

    expect(downstream.data.lanes.arrayElements[0].kind.value.toInt(), 1);
    expect(downstream.data.lanes.arrayElements[0].payload.value.toInt(), 0x155);
    expect(downstream.data.lanes.arrayElements[1].kind.value.toInt(), 2);
    expect(downstream.data.lanes.arrayElements[1].payload.value.toInt(), 0x2aa);
    await Simulator.endSimulation();
  });

  for (final banked in [false, true]) {
    test(
        '${banked ? 'banked' : 'flat'} storage matches a randomized '
        'atomic-bundle reference model', () async {
      final harness = _Harness(
        bankingTopology: banked
            ? CountedQueueBankingTopology(
                capacity: 5,
                laneCount: 3,
                bankCount: 5,
              )
            : null,
      );
      await harness.start();
      final model = <int>[];
      final random = Random(0x51de);
      var nextValue = 1;
      int? lockedOfferCount;

      for (var cycle = 0; cycle < 250; cycle++) {
        final offeredCount = random.nextInt(5);
        final offeredValues = [
          for (var lane = 0; lane < 3; lane++) nextValue++ & 0xff,
        ];
        final inputValid = random.nextBool();
        final outputReady = random.nextBool();
        final requestedDequeue = random.nextInt(5);

        harness.offer(offeredValues, offeredCount);
        harness.upstream.valid.inject(inputValid ? 1 : 0);
        harness.downstream.ready.inject(outputReady ? 1 : 0);
        harness.dequeueCount.inject(requestedDequeue);
        await Simulator.tick();

        final offeredOutput = lockedOfferCount ?? min(model.length, 3);
        expect(harness.downstream.valid.value.toBool(), model.isNotEmpty,
            reason: 'cycle $cycle output validity');
        expect(harness.downstream.data.validCount.value.toInt(), offeredOutput,
            reason: 'cycle $cycle output count');
        for (var lane = 0; lane < offeredOutput; lane++) {
          expect(
              harness.downstream.data.lanes.arrayElements[lane].value.toInt(),
              model[lane],
              reason: 'cycle $cycle lane $lane');
        }

        final dequeueAccepted = outputReady && model.isNotEmpty;
        final removed = dequeueAccepted
            ? requestedDequeue == 0
                ? 1
                : min(requestedDequeue, offeredOutput)
            : 0;
        final inputCountValid = offeredCount >= 1 && offeredCount <= 3;
        final expectedReady =
            !inputCountValid || offeredCount <= 5 - model.length + removed;
        expect(harness.upstream.ready.value.toBool(), expectedReady,
            reason: 'cycle $cycle input readiness');
        final enqueueAccepted = inputValid && expectedReady && inputCountValid;
        expect(harness.queue.acceptedDequeueCount.value.toInt(), removed,
            reason: 'cycle $cycle removed count');
        expect(harness.queue.acceptedEnqueueCount.value.toInt(),
            enqueueAccepted ? offeredCount : 0,
            reason: 'cycle $cycle enqueued count');

        await harness.clk.nextPosedge;
        if (lockedOfferCount == null && model.isNotEmpty && !outputReady) {
          lockedOfferCount = offeredOutput;
        }
        if (dequeueAccepted) {
          lockedOfferCount = null;
        }
        model.removeRange(0, removed);
        if (enqueueAccepted) {
          model.addAll(offeredValues.take(offeredCount));
        }
        expect(harness.queue.occupancy.value.toInt(), model.length,
            reason: 'cycle $cycle occupancy');
      }
      await Simulator.endSimulation();
    });
  }
}
