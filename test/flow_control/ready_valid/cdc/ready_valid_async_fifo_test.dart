// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_async_fifo_test.dart
// Tests typed ready/valid asynchronous FIFO clock-domain crossings.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Packet extends LogicStructure {
  Logic get tag => elements[0];
  Logic get payload => elements[1];

  _Packet()
      : super([Logic(name: 'tag', width: 4), Logic(name: 'payload', width: 8)],
            name: 'packet');

  _Packet._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _Packet clone({String? name}) => _Packet._clone(this, name: name);
}

Future<void> waitPosedges(Logic clk, int count) async {
  for (var index = 0; index < count; index++) {
    await clk.nextPosedge;
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('crosses ordered offers between independent clock domains', () async {
    final writeClk = SimpleClockGenerator(10).clk;
    final readClk = SimpleClockGenerator(14).clk;
    final writeReset = Logic();
    final readReset = Logic();
    final upstream = ReadyValidInterface<_Packet>(_Packet());
    final downstream = ReadyValidInterface<_Packet>(_Packet());
    final fifo = ReadyValidAsyncFifo<_Packet>(
        writeClk: writeClk,
        readClk: readClk,
        writeReset: writeReset,
        readReset: readReset,
        upstream: upstream,
        downstream: downstream,
        depth: 4);
    await fifo.build();
    unawaited(Simulator.run());

    writeReset.inject(1);
    readReset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await waitPosedges(writeClk, 2);
    writeReset.inject(0);
    readReset.inject(0);
    await waitPosedges(writeClk, 3);

    for (final (tag, payload) in [(1, 0x11), (2, 0x22), (3, 0x33)]) {
      upstream.valid.inject(1);
      upstream.data.tag.inject(tag);
      upstream.data.payload.inject(payload);
      await writeClk.nextPosedge;
      expect(upstream.ready.previousValue, LogicValue.one);
    }
    upstream.valid.inject(0);

    await waitPosedges(readClk, 4);
    final observed = <(int, int)>[];
    for (var index = 0; index < 3; index++) {
      expect(downstream.valid.value, LogicValue.one);
      observed.add((
        downstream.data.tag.value.toInt(),
        downstream.data.payload.value.toInt()
      ));
      downstream.ready.inject(1);
      await readClk.nextPosedge;
      downstream.ready.inject(0);
      await readClk.nextPosedge;
    }

    expect(observed, [(1, 0x11), (2, 0x22), (3, 0x33)]);
    expect(downstream.valid.value, LogicValue.zero);
    expect(fifo.downstream.contract, ReadyValidContract.irrevocable);
    await Simulator.endSimulation();
  });

  test('applies backpressure at depth two without losing queued offers',
      () async {
    final writeClk = SimpleClockGenerator(10).clk;
    final readClk = SimpleClockGenerator(14).clk;
    final writeReset = Logic();
    final readReset = Logic();
    final upstream = ReadyValidInterface<_Packet>(_Packet());
    final downstream = ReadyValidInterface<_Packet>(_Packet());
    final fifo = ReadyValidAsyncFifo<_Packet>(
        writeClk: writeClk,
        readClk: readClk,
        writeReset: writeReset,
        readReset: readReset,
        upstream: upstream,
        downstream: downstream,
        depth: 2);
    await fifo.build();
    unawaited(Simulator.run());

    writeReset.inject(1);
    readReset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await waitPosedges(writeClk, 2);
    writeReset.inject(0);
    readReset.inject(0);
    await waitPosedges(writeClk, 3);

    for (final (tag, payload) in [(1, 0x11), (2, 0x22)]) {
      upstream.valid.inject(1);
      upstream.data.tag.inject(tag);
      upstream.data.payload.inject(payload);
      await writeClk.nextPosedge;
      expect(upstream.ready.previousValue, LogicValue.one);
    }

    upstream.data.tag.inject(3);
    upstream.data.payload.inject(0x33);
    await writeClk.nextPosedge;
    expect(upstream.ready.previousValue, LogicValue.zero);
    expect(upstream.ready.value, LogicValue.zero);

    upstream.valid.inject(0);
    await waitPosedges(readClk, 4);
    downstream.ready.inject(1);
    for (final (tag, payload) in [(1, 0x11), (2, 0x22)]) {
      await readClk.nextPosedge;
      expect(downstream.valid.previousValue, LogicValue.one);
      expect(downstream.data.tag.previousValue, LogicValue.ofInt(tag, 4));
      expect(
          downstream.data.payload.previousValue, LogicValue.ofInt(payload, 8));
    }

    expect(downstream.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('common reset flushes an accepted offer', () async {
    final writeClk = SimpleClockGenerator(10).clk;
    final readClk = SimpleClockGenerator(14).clk;
    final writeReset = Logic();
    final readReset = Logic();
    final upstream = ReadyValidInterface<_Packet>(_Packet());
    final downstream = ReadyValidInterface<_Packet>(_Packet());
    final fifo = ReadyValidAsyncFifo<_Packet>(
        writeClk: writeClk,
        readClk: readClk,
        writeReset: writeReset,
        readReset: readReset,
        upstream: upstream,
        downstream: downstream,
        depth: 4);
    await fifo.build();
    unawaited(Simulator.run());

    writeReset.inject(1);
    readReset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await waitPosedges(writeClk, 3);
    writeReset.inject(0);
    readReset.inject(0);
    await waitPosedges(writeClk, 3);

    upstream.valid.inject(1);
    upstream.data.tag.inject(1);
    upstream.data.payload.inject(0x11);
    await writeClk.nextPosedge;
    expect(upstream.ready.previousValue, LogicValue.one);

    upstream.valid.inject(0);
    writeReset.inject(1);
    readReset.inject(1);
    await waitPosedges(writeClk, 3);
    writeReset.inject(0);
    readReset.inject(0);
    await waitPosedges(readClk, 4);

    expect(downstream.valid.value, LogicValue.zero);
    expect(upstream.ready.value, LogicValue.one);
    await Simulator.endSimulation();
  });
}
