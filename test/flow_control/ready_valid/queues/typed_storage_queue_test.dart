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
  Logic get valueField => elements.single;

  _Payload(Logic value, {String? name})
      : super([value], name: name ?? 'payload');

  @override
  _Payload clone({String? name}) =>
      _Payload(valueField.cloneTyped(), name: name ?? this.name);
}

Logic _payload(String domain, {bool badClone = false}) =>
    _Payload(_Domain(domain, name: 'value', badClone: badClone));

ReadyValidStorageQueue<Logic> _queue(Logic input, Logic output,
        {int outputBufferDepth = 1, int? almostFullThreshold, Logic? flush}) =>
    ReadyValidStorageQueue<Logic>(
      clk: Logic(),
      reset: Logic(),
      upstream: ReadyAndValidInterface(input),
      downstream: ReadyAndValidInterface(output),
      storageDepth: 2,
      outputBufferDepth: outputBufferDepth,
      almostFullThreshold: almostFullThreshold,
      flush: flush,
    );

ReadyValidQueueBank<Logic> _bank(Logic input, List<Logic> outputs,
        {Logic? flush}) =>
    ReadyValidQueueBank<Logic>(
      clk: Logic(),
      reset: Logic(),
      enqueue: ReadyAndValidInterface(
          PoolRequest<Logic>(input, poolCount: outputs.length)),
      downstreams: [
        for (final output in outputs) ReadyAndValidInterface<Logic>(output)
      ],
      storageDepth: 2,
      flush: flush,
    );

void main() {
  tearDown(Simulator.reset);

  test('storage queue validates schemas and distinguishes configurations', () {
    Logic packed() => Logic(width: 8, name: 'payload');
    for (final depth in [0, 1]) {
      expect(
          () => _queue(_payload('a'), _payload('b'), outputBufferDepth: depth),
          throwsArgumentError);
      expect(() => _queue(_payload('a'), packed(), outputBufferDepth: depth),
          returnsNormally);
      expect(() => _queue(packed(), _payload('a'), outputBufferDepth: depth),
          returnsNormally);
    }
    expect(() => _queue(_payload('a', badClone: true), packed()),
        throwsA(isA<LogicConstructionException>()));
    expect(() => _queue(packed(), _payload('a', badClone: true)),
        throwsA(isA<LogicConstructionException>()));
    expect(_queue(_payload('a'), packed()).definitionName,
        equals(_queue(_payload('b'), packed()).definitionName));
    expect(_queue(packed(), packed()).definitionName,
        isNot(_queue(packed(), packed(), flush: Logic()).definitionName));
    expect(
        _queue(packed(), packed()).definitionName,
        isNot(
            _queue(packed(), packed(), almostFullThreshold: 1).definitionName));
  });

  test('resolved storage binding validates declared endpoint schemas', () {
    final binding = readyValidPortableStorageQueueImplementation<Logic>()
        .resolve(ReadyValidStorageQueueRequest(
            dataWidth: 8, depth: 2, requestedOutputLatency: 1));
    expect(
        () => binding.instantiate(
              clk: Logic(),
              reset: Logic(),
              flush: Logic(),
              upstream: ReadyAndValidInterface(_payload('a')),
              downstream: ReadyAndValidInterface(_payload('b')),
              name: 'storage',
            ),
        throwsArgumentError);
  });

  test('queue bank checks each independent output against its source', () {
    Logic packed() => Logic(width: 8, name: 'payload');
    expect(() => _bank(_payload('a'), [_payload('a'), _payload('b')]),
        throwsArgumentError);
    expect(
        () => _bank(_payload('a'), [packed(), _payload('a')]), returnsNormally);
    expect(
        () => _bank(packed(), [_payload('a'), _payload('b')]), returnsNormally);
    expect(() => _bank(packed(), [_payload('a', badClone: true), packed()]),
        throwsA(isA<LogicConstructionException>()));
    expect(_bank(packed(), [_payload('a'), packed()]).definitionName,
        equals(_bank(packed(), [_payload('b'), packed()]).definitionName));
    expect(_bank(packed(), [packed()]).definitionName,
        isNot(_bank(packed(), [packed()], flush: Logic()).definitionName));
  });

  test('storage queue retains a four-state typed payload under backpressure',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyAndValidInterface<Logic>(_payload('a'));
    final downstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final queue = ReadyValidStorageQueue<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      storageDepth: 2,
    );
    await queue.build();
    unawaited(Simulator.run());
    try {
      reset.inject(1);
      upstream.valid.inject(0);
      downstream.ready.inject(0);
      await clk.nextPosedge;
      await clk.nextNegedge;
      reset.inject(0);
      final value = LogicValue.ofString('10xz0101');
      (upstream.data as _Payload).valueField.inject(value);
      upstream.valid.inject(1);
      await clk.nextPosedge;
      expect(upstream.ready.previousValue!.toBool(), isTrue);
      await clk.nextNegedge;
      upstream.valid.inject(0);
      for (var cycle = 0;
          cycle < 10 && downstream.valid.value != LogicValue.one;
          cycle++) {
        await clk.nextPosedge;
        await clk.nextNegedge;
      }
      expect(downstream.valid.value, LogicValue.one);
      expect(downstream.data.value, value);
      await clk.nextPosedge;
      await clk.nextNegedge;
      expect(downstream.valid.value, LogicValue.one);
      expect(downstream.data.value, value);
      downstream.ready.inject(1);
      await clk.nextPosedge;
      expect(downstream.valid.previousValue!.toBool(), isTrue);
      expect(downstream.data.previousValue, value);
    } finally {
      await Simulator.endSimulation();
    }
  });
}
