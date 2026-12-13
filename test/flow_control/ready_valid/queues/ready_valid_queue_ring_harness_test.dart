// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_queue_ring_harness_test.dart
// Tests ring-backed queue ordering with ROHD-VF backpressure.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart' as vf;
import 'package:test/test.dart';

class _FifoPayload extends LogicStructure {
  Logic get data => elements[0];

  _FifoPayload() : super([Logic(name: 'value', width: 8)], name: 'fifoPayload');

  _FifoPayload._fromStructure(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _FifoPayload clone({String? name}) =>
      _FifoPayload._fromStructure(this, name: name);
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('ring-backed queue preserves ordering under VF checked backpressure',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<_FifoPayload>(_FifoPayload());
    final downstream = ReadyValidInterface<_FifoPayload>(_FifoPayload());
    final fifo = ReadyValidQueue<_FifoPayload>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        storage: ReadyValidQueueStorage.ring,
        depth: 2);
    await fifo.build();
    final statusChecker = vf.ReadyValidStorageStatusChecker(
        'statusChecker', null,
        clk: clk,
        reset: reset,
        capacity: fifo.capacity,
        occupancy: fifo.occupancy,
        empty: fifo.empty,
        full: fifo.full,
        reportViolations: false);

    final codec = vf.ReadyValidChannelCodec<_FifoPayload, LogicValue>(
        drive: (payload, value) => payload.data.inject(value),
        sample: (payload, {required previous}) =>
            previous ? payload.data.previousValue! : payload.data.value);
    final values = [0x11, 0x22, 0x33, 0x44]
        .map((value) => LogicValue.ofInt(value, 8))
        .toList(growable: false);
    final upstreamMonitor =
        vf.ReadyValidChannelMonitor<_FifoPayload, LogicValue>(
            'upstreamMonitor', null,
            clk: clk,
            reset: reset,
            ready: upstream.ready,
            valid: upstream.valid,
            data: upstream.data,
            codec: codec);
    final downstreamMonitor =
        vf.ReadyValidChannelMonitor<_FifoPayload, LogicValue>(
            'downstreamMonitor', null,
            clk: clk,
            reset: reset,
            ready: downstream.ready,
            valid: downstream.valid,
            data: downstream.data,
            codec: codec);
    final observed = vf.FlowScoreboard<LogicValue, Never>.strict()
      ..expectAll(values);
    final acceptedValues = <LogicValue>[];
    final upstreamSubscription = upstreamMonitor.stream
        .listen((transfer) => acceptedValues.add(transfer.payload));
    final downstreamSubscription = downstreamMonitor.stream.listen((transfer) {
      observed.observe(transfer.payload,
          cycle: transfer.cycle!, endpoint: 'downstream');
    });

    expect(
        fifo.downstream, isA<IrrevocableReadyValidInterface<_FifoPayload>>());
    expect(fifo.downstream.contract, ReadyValidContract.irrevocable);

    unawaited(upstreamMonitor.run(vf.Phase()));
    unawaited(downstreamMonitor.run(vf.Phase()));
    unawaited(statusChecker.run(vf.Phase()));
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    var valueIndex = 0;
    for (var cycle = 0; cycle < 24; cycle++) {
      downstream.ready.inject(cycle % 4 == 0 ? 1 : 0);
      if (valueIndex < values.length) {
        upstream.valid.inject(1);
        upstream.data.data.inject(values[valueIndex]);
      } else {
        upstream.valid.inject(0);
      }

      await clk.nextPosedge;
      if (upstream.valid.previousValue!.toBool() &&
          upstream.ready.previousValue!.toBool()) {
        valueIndex++;
      }
    }
    await Simulator.endSimulation();
    await upstreamSubscription.cancel();
    await downstreamSubscription.cancel();

    expect(valueIndex, values.length);
    expect(acceptedValues, values);
    expect(observed.failures, isEmpty);
    expect(observed.verifyComplete(), isEmpty);
    expect(statusChecker.violations, isEmpty);
  });

  test('ring-backed queue survives seeded VF source and sink activity',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<_FifoPayload>(_FifoPayload());
    final downstream = ReadyValidInterface<_FifoPayload>(_FifoPayload());
    final fifo = ReadyValidQueue<_FifoPayload>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        storage: ReadyValidQueueStorage.ring,
        depth: 4);
    await fifo.build();

    final codec = vf.ReadyValidChannelCodec<_FifoPayload, LogicValue>(
        drive: (payload, value) => payload.data.inject(value),
        sample: (payload, {required previous}) =>
            previous ? payload.data.previousValue! : payload.data.value);
    final values = List.generate(48, (index) => LogicValue.ofInt(index, 8),
        growable: false);
    final sourceActivity = vf.ReadyValidChannelActivity.seededRandom(
        seed: 0x5eed, activeProbability: 0.72);
    final sinkActivity = vf.ReadyValidChannelActivity.seededRandom(
        seed: 0xc0de, activeProbability: 0.61);
    final upstreamMonitor =
        vf.ReadyValidChannelMonitor<_FifoPayload, LogicValue>(
            'seededUpstreamMonitor', null,
            clk: clk,
            reset: reset,
            ready: upstream.ready,
            valid: upstream.valid,
            data: upstream.data,
            codec: codec);
    final downstreamMonitor =
        vf.ReadyValidChannelMonitor<_FifoPayload, LogicValue>(
            'seededDownstreamMonitor', null,
            clk: clk,
            reset: reset,
            ready: downstream.ready,
            valid: downstream.valid,
            data: downstream.data,
            codec: codec);
    final observed = vf.FlowScoreboard<LogicValue, Never>.strict()
      ..expectAll(values);
    final acceptedValues = <LogicValue>[];
    final upstreamSubscription = upstreamMonitor.stream
        .listen((transfer) => acceptedValues.add(transfer.payload));
    final downstreamSubscription = downstreamMonitor.stream.listen((transfer) {
      observed.observe(transfer.payload,
          cycle: transfer.cycle!, endpoint: 'seededDownstream');
    });

    unawaited(upstreamMonitor.run(vf.Phase()));
    unawaited(downstreamMonitor.run(vf.Phase()));
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    var valueIndex = 0;
    var offerPending = false;
    for (var cycle = 0; cycle < 256 && valueIndex < values.length; cycle++) {
      downstream.ready.inject(sinkActivity.isActive(cycle) ? 1 : 0);
      if (!offerPending && sourceActivity.isActive(cycle)) {
        offerPending = true;
      }
      if (offerPending) {
        upstream.valid.inject(1);
        upstream.data.data.inject(values[valueIndex]);
      } else {
        upstream.valid.inject(0);
      }

      await clk.nextPosedge;
      if (upstream.valid.previousValue!.toBool() &&
          upstream.ready.previousValue!.toBool()) {
        valueIndex++;
        offerPending = false;
      }
    }
    expect(valueIndex, values.length,
        reason: 'Seeded source did not finish within the campaign bound.');

    upstream.valid.inject(0);
    downstream.ready.inject(1);
    for (var cycle = 0; cycle < 8; cycle++) {
      await clk.nextPosedge;
    }
    await Simulator.endSimulation();
    await upstreamSubscription.cancel();
    await downstreamSubscription.cancel();

    expect(acceptedValues, values);
    expect(observed.failures, isEmpty);
    expect(observed.verifyComplete(), isEmpty);
  });
}
