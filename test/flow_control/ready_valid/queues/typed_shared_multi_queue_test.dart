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

class _Payload extends LogicStructure {
  Logic get field => elements.single;

  _Payload(Logic value, {String? name})
      : super([value], name: name ?? 'payload');

  @override
  _Payload clone({String? name}) =>
      _Payload(field.cloneTyped(), name: name ?? this.name);
}

Logic _payload(String domain, {bool badClone = false}) =>
    _Payload(_Domain(domain, name: 'value', badClone: badClone));

ReadyValidSharedMultiQueue<Logic> _shared(Logic input, Logic output,
        {Logic? flush}) =>
    ReadyValidSharedMultiQueue<Logic>(
      clk: Logic(),
      reset: Logic(),
      enqueue: ReadyAndValidInterface(PoolRequest<Logic>(input, poolCount: 2)),
      dequeueRequest: ReadyAndValidInterface(Logic()),
      dequeueResponse:
          ReadyAndValidInterface(PoolRequest<Logic>(output, poolCount: 2)),
      queueCount: 2,
      capacity: 4,
      flush: flush,
    );

ParallelHeadSharedMultiQueue<Logic> _cached(Logic input,
    {required bool synchronous,
    Logic? flush,
    Logic? clk,
    Logic? reset,
    ReadyValidInterface<PoolRequest<Logic>>? enqueue,
    ReadyValidInterface<Logic>? dequeueRequest}) {
  final source = enqueue ??
      ReadyAndValidInterface(PoolRequest<Logic>(input, poolCount: 2));
  final request = dequeueRequest ?? ReadyAndValidInterface<Logic>(Logic());
  if (synchronous) {
    return ReadyValidSynchronousCachedHeadSharedMultiQueue<Logic>(
      clk: clk ?? Logic(),
      reset: reset ?? Logic(),
      enqueue: source,
      dequeueRequest: request,
      queueCount: 2,
      capacity: 4,
      flush: flush,
    );
  }
  return ReadyValidCachedHeadSharedMultiQueue<Logic>(
    clk: clk ?? Logic(),
    reset: reset ?? Logic(),
    enqueue: source,
    dequeueRequest: request,
    queueCount: 2,
    capacity: 4,
    flush: flush,
  );
}

void main() {
  tearDown(Simulator.reset);

  test('shared queue checks payloads and shares names across equal widths', () {
    Logic packed() => Logic(width: 8, name: 'payload');
    expect(() => _shared(_payload('a'), _payload('b')), throwsArgumentError);
    expect(() => _shared(_payload('a'), packed()), returnsNormally);
    expect(() => _shared(packed(), _payload('b')), returnsNormally);
    expect(() => _shared(_payload('a', badClone: true), packed()),
        throwsA(isA<LogicConstructionException>()));
    expect(() => _shared(packed(), _payload('a', badClone: true)),
        throwsA(isA<LogicConstructionException>()));
    expect(_shared(_payload('a'), packed()).definitionName,
        equals(_shared(_payload('b'), packed()).definitionName));
    expect(_shared(packed(), _payload('a')).definitionName,
        equals(_shared(packed(), _payload('b')).definitionName));
    expect(_shared(packed(), packed()).definitionName,
        isNot(_shared(packed(), packed(), flush: Logic()).definitionName));
  });

  for (final synchronous in [false, true]) {
    test('cached heads retain typed schema; synchronous=$synchronous', () {
      final queue = _cached(_payload('a'), synchronous: synchronous);
      expect(queue.queueHeads, everyElement(isA<_Payload>()));
      expect(
          (queue.queueHeads.first as _Payload).field,
          isA<_Domain>().having(
              (domain) => domain.payloadShapeMetadata, 'metadata', 'a'));
      expect(
          () =>
              _cached(_payload('a', badClone: true), synchronous: synchronous),
          throwsA(isA<LogicConstructionException>()));
      expect(
          (queue as Module).definitionName,
          equals((_cached(_payload('b'), synchronous: synchronous) as Module)
              .definitionName));
      expect(
          (queue as Module).definitionName,
          isNot(
              (_cached(_payload('a'), synchronous: synchronous, flush: Logic())
                      as Module)
                  .definitionName));
    });

    test('cached head retains four-state data; synchronous=$synchronous',
        () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final enqueue = ReadyAndValidInterface(
          PoolRequest<Logic>(_payload('a'), poolCount: 2));
      final request = ReadyAndValidInterface<Logic>(Logic());
      final queue = _cached(_payload('a'),
          synchronous: synchronous,
          clk: clk,
          reset: reset,
          enqueue: enqueue,
          dequeueRequest: request);
      await (queue as Module).build();
      unawaited(Simulator.run());
      try {
        reset.inject(1);
        enqueue.valid.inject(0);
        request.valid.inject(0);
        request.data.inject(0);
        await clk.nextPosedge;
        await clk.nextNegedge;
        reset.inject(0);
        final value = LogicValue.ofString('10xz0101');
        (enqueue.data.data as _Payload).field.inject(value);
        enqueue.data.pool.inject(0);
        enqueue.valid.inject(1);
        await clk.nextPosedge;
        expect(enqueue.ready.previousValue, LogicValue.one);
        await clk.nextNegedge;
        enqueue.valid.inject(0);
        expect(queue.headAvailableQueues.value[0], LogicValue.one);
        expect(queue.queueHeads[0].value, value);
        await clk.nextPosedge;
        await clk.nextNegedge;
        expect(queue.headAvailableQueues.value[0], LogicValue.one);
        expect(queue.queueHeads[0].value, value);
      } finally {
        await Simulator.endSimulation();
      }
    });
  }
}
