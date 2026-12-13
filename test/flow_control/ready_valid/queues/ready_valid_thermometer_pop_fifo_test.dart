// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_thermometer_pop_fifo_test.dart
// Tests scalar-ingress thermometer-pop FIFO behavior.
//
// 2026 October 30
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Domain extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;
  final bool changeInSlot;

  _Domain(this.payloadShapeMetadata, {this.changeInSlot = false, super.name})
      : super(width: 8);

  @override
  _Domain clone({String? name}) => _Domain(
        changeInSlot && (name?.startsWith('slot_') ?? false)
            ? 'changed'
            : payloadShapeMetadata,
        changeInSlot: changeInSlot,
        name: name ?? this.name,
      );
}

ReadyValidThermometerPopFifo<Logic> _typedFifo(Logic payload, {Logic? flush}) =>
    ReadyValidThermometerPopFifo<Logic>(
      clk: Logic(),
      reset: Logic(),
      upstream: ReadyAndValidInterface(payload),
      popMask: Logic(width: 2),
      laneCount: 2,
      capacity: 3,
      flush: flush,
    );

class _Harness {
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final popMask = Logic(width: 3);
  late final ReadyAndValidInterface<Logic> upstream;
  late final ReadyValidThermometerPopFifo<Logic> fifo;

  _Harness() {
    upstream = ReadyAndValidInterface(Logic(name: 'input', width: 8));
    fifo = ReadyValidThermometerPopFifo(
      clk: clk,
      reset: reset,
      upstream: upstream,
      popMask: popMask,
      laneCount: 3,
      capacity: 3,
    );
  }

  Future<void> start() async {
    await fifo.build();
    unawaited(Simulator.run());
    reset.inject(1);
    popMask.inject(0);
    upstream
      ..valid.inject(0)
      ..data.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    await Simulator.tick();
  }

  Future<void> push(int value) async {
    while (upstream.ready.value != LogicValue.one) {
      await clk.nextNegedge;
    }
    upstream
      ..valid.inject(1)
      ..data.inject(value);
    await Simulator.tick();
    await clk.nextPosedge;
    upstream.valid.inject(0);
    await Simulator.tick();
  }

  List<int> headValues() => [
        for (final lane in fifo.head.lanes.arrayElements) lane.value.toInt(),
      ];
}

void main() {
  tearDown(Simulator.reset);

  test('typed head windows retain payload schemas and definition identity', () {
    Logic payload(String domain) => _Domain(domain, name: 'data');
    final fifo = _typedFifo(payload('a'));
    for (final lane in fifo.head.lanes.arrayElements) {
      expect(lane,
          isA<_Domain>().having((d) => d.payloadShapeMetadata, 'format', 'a'));
    }
    expect(
        fifo.definitionName, equals(_typedFifo(payload('b')).definitionName));
    expect(fifo.definitionName,
        isNot(_typedFifo(payload('a'), flush: Logic()).definitionName));
  });

  test('rejects a payload clone that changes format in FIFO storage', () {
    expect(() => _typedFifo(_Domain('a', name: 'data', changeInSlot: true)),
        throwsA(isA<LogicConstructionException>()));
  });

  test('pops an oldest prefix and admits same-cycle scalar replacement',
      () async {
    final harness = _Harness();
    await harness.start();
    try {
      await harness.push(0x10);
      await harness.push(0x11);
      await harness.push(0x12);
      await Simulator.tick();

      expect(harness.fifo.headValid.value, LogicValue.one);
      expect(harness.fifo.head.validCount.value.toInt(), 3);
      expect(harness.headValues(), [0x10, 0x11, 0x12]);
      expect(harness.fifo.full.value, LogicValue.one);

      harness
        ..popMask.inject(0x3)
        ..upstream.valid.inject(1)
        ..upstream.data.inject(0x20);
      await harness.clk.nextPosedge;
      harness.upstream.valid.inject(0);
      harness.popMask.inject(0);
      await Simulator.tick();

      expect(harness.fifo.occupancy.value.toInt(), 2);
      expect(harness.headValues().take(2), [0x12, 0x20]);
      expect(harness.fifo.acceptedPopCount.value.toInt(), 0);
    } finally {
      await Simulator.endSimulation();
    }
  });

  test('rejects sparse and oversized pop masks without removing data',
      () async {
    final harness = _Harness();
    await harness.start();
    try {
      await harness.push(0x30);
      await harness.push(0x31);
      await Simulator.tick();

      harness.popMask.inject(0x5);
      await Simulator.tick();
      expect(harness.fifo.invalidPopMask.value, LogicValue.one);
      await harness.clk.nextPosedge;
      expect(harness.fifo.occupancy.value.toInt(), 2);
      expect(harness.headValues().take(2), [0x30, 0x31]);

      harness.popMask.inject(0x7);
      await Simulator.tick();
      expect(harness.fifo.invalidPopMask.value, LogicValue.one);
      await harness.clk.nextPosedge;
      expect(harness.fifo.occupancy.value.toInt(), 2);
    } finally {
      await Simulator.endSimulation();
    }
  });
}
