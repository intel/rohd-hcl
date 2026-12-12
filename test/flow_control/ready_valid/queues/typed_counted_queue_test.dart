// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Domain extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;
  final bool badClone;

  _Domain(this.payloadShapeMetadata, {this.badClone = false, super.name})
      : super(width: 8);

  @override
  _Domain clone({String? name}) =>
      _Domain(badClone ? 'changed' : payloadShapeMetadata,
          name: name ?? this.name);
}

TypedLogicArray<Logic, LogicValue> _lanes(List<String?> domains,
        {int unpacked = 0, bool badClone = false}) =>
    TypedLogicArray<Logic, LogicValue>([2], ({name}) {
      final domain = domains[name!.endsWith('0') ? 0 : 1];
      return domain == null
          ? Logic(name: name, width: 8)
          : _Domain(domain, name: name, badClone: badClone);
    }, name: 'lanes', numUnpackedDimensions: unpacked);

CompactedLanes<Logic> _counted(TypedLogicArray<Logic, LogicValue> lanes) =>
    CompactedLanes(lanes, countWidth: 2);

CountedQueueBankingTopology _topology() =>
    CountedQueueBankingTopology(capacity: 4, laneCount: 2, bankCount: 2);

Module _queue(TypedLogicArray<Logic, LogicValue> inputs,
    TypedLogicArray<Logic, LogicValue> outputs,
    {required bool prefetched,
    int dequeueWidth = 2,
    int countWidth = 2,
    Logic? flush,
    int? almostFullThreshold}) {
  final upstream =
      ReadyAndValidInterface(CompactedLanes(inputs, countWidth: countWidth));
  final downstream =
      ReadyAndValidInterface(CompactedLanes(outputs, countWidth: countWidth));
  if (prefetched) {
    return ReadyValidSynchronousPrefetchedCountedQueue<Logic>(
      clk: Logic(),
      reset: Logic(),
      upstream: upstream,
      downstream: downstream,
      dequeueCount: Logic(width: dequeueWidth),
      capacity: 4,
      bankingTopology: _topology(),
      almostFullThreshold: almostFullThreshold,
      flush: flush,
    );
  }
  return ReadyValidCountedQueue<Logic>(
    clk: Logic(),
    reset: Logic(),
    upstream: upstream,
    downstream: downstream,
    dequeueCount: Logic(width: dequeueWidth),
    capacity: 4,
    almostFullThreshold: almostFullThreshold,
    flush: flush,
  );
}

void main() {
  tearDown(Simulator.reset);

  for (final prefetched in [false, true]) {
    test('counted queue validates routed schemas; prefetched=$prefetched', () {
      TypedLogicArray<Logic, LogicValue> lanes(String? first, String? second,
              {int unpacked = 0}) =>
          _lanes([first, second], unpacked: unpacked);

      expect(
          () => _queue(lanes('a', 'b'), lanes(null, null),
              prefetched: prefetched),
          throwsArgumentError);
      expect(
          () =>
              _queue(lanes('a', 'a'), lanes('a', 'b'), prefetched: prefetched),
          throwsArgumentError);
      expect(
          () => _queue(lanes('a', 'a'), lanes(null, null),
              prefetched: prefetched),
          returnsNormally);
      expect(
          () => _queue(lanes(null, null), lanes('a', 'b'),
              prefetched: prefetched),
          returnsNormally);
      expect(
          () => _queue(_lanes(['a', 'a'], badClone: true), lanes(null, null),
              prefetched: prefetched),
          throwsA(isA<LogicConstructionException>()));
      final base =
          _queue(lanes('a', 'a'), lanes(null, null), prefetched: prefetched);
      expect(
          base.definitionName,
          equals(
              _queue(lanes('b', 'b'), lanes(null, null), prefetched: prefetched)
                  .definitionName));
      expect(
          base.definitionName,
          equals(_queue(lanes('a', 'a', unpacked: 1), lanes(null, null),
                  prefetched: prefetched)
              .definitionName));
      expect(
          base.definitionName,
          isNot(_queue(lanes('a', 'a'), lanes(null, null),
                  prefetched: prefetched, dequeueWidth: 3)
              .definitionName));
      expect(
          _queue(lanes('a', 'a'), lanes(null, null),
                  prefetched: prefetched, dequeueWidth: 3)
              .definitionName,
          isNot(_queue(lanes('a', 'a'), lanes(null, null),
                  prefetched: prefetched, dequeueWidth: 3, countWidth: 3)
              .definitionName));
      expect(
          base.definitionName,
          isNot(_queue(lanes('a', 'a'), lanes(null, null),
                  prefetched: prefetched, flush: Logic())
              .definitionName));
      expect(
          base.definitionName,
          isNot(_queue(lanes('a', 'a'), lanes(null, null),
                  prefetched: prefetched, almostFullThreshold: 2)
              .definitionName));
    });
  }

  for (final banked in [false, true]) {
    test('counted queue retains four-state lanes while stalled; banked=$banked',
        () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final upstream = ReadyAndValidInterface(_counted(_lanes(['a', 'a'])));
      final downstream = ReadyAndValidInterface(_counted(_lanes([null, null])));
      final dequeueCount = Logic(width: 2);
      final queue = ReadyValidCountedQueue<Logic>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        dequeueCount: dequeueCount,
        capacity: 4,
        bankingTopology: banked ? _topology() : null,
      );
      await queue.build();
      unawaited(Simulator.run());
      try {
        reset.inject(1);
        upstream.valid.inject(0);
        downstream.ready.inject(0);
        dequeueCount.inject(2);
        await clk.nextPosedge;
        await clk.nextNegedge;
        reset.inject(0);
        final values = [
          LogicValue.ofString('10xz0101'),
          LogicValue.ofString('01zx1010'),
        ];
        for (var lane = 0; lane < 2; lane++) {
          upstream.data.lanes.arrayElements[lane].inject(values[lane]);
        }
        upstream.data.validCount.inject(2);
        upstream.valid.inject(1);
        await clk.nextPosedge;
        expect(upstream.ready.previousValue, LogicValue.one);
        await clk.nextNegedge;
        upstream.valid.inject(0);
        expect(downstream.valid.value, LogicValue.one);
        expect(downstream.data.validCount.value.toInt(), 2);
        for (var lane = 0; lane < 2; lane++) {
          expect(downstream.data.lanes.arrayElements[lane].value, values[lane]);
        }
        await clk.nextPosedge;
        await clk.nextNegedge;
        expect(downstream.valid.value, LogicValue.one);
        for (var lane = 0; lane < 2; lane++) {
          expect(downstream.data.lanes.arrayElements[lane].value, values[lane]);
        }
        downstream.ready.inject(1);
        await clk.nextPosedge;
        expect(downstream.valid.previousValue, LogicValue.one);
      } finally {
        await Simulator.endSimulation();
      }
    });
  }
}
