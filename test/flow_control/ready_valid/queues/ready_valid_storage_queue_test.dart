// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_storage_queue_test.dart
// Tests ready/valid queues with late-bound storage implementations.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('tracks total occupancy, watermarks, and registered output', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final downstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final fifo = ReadyValidStorageQueue<Logic>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        storageDepth: 2,
        requestedStorageLatency: 2,
        almostFullThreshold: 3,
        almostEmptyThreshold: 1);
    expect(fifo.implementationDetails, isNull);
    await fifo.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    expect(fifo.empty.value, LogicValue.one);
    expect(fifo.almostEmpty.value, LogicValue.one);

    upstream.valid.inject(1);
    upstream.data.inject(0x11);
    await clk.nextPosedge;
    upstream.data.inject(0x22);
    await clk.nextPosedge;
    upstream.data.inject(0x33);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    await clk.nextPosedge;
    expect(fifo.occupancy.value.toInt(), 3);
    expect(fifo.almostFull.value, LogicValue.one);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0x11);

    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.data.value.toInt(), 0x22);
    await clk.nextPosedge;
    expect(downstream.data.value.toInt(), 0x33);
    await clk.nextPosedge;
    downstream.ready.inject(0);
    expect(fifo.empty.value, LogicValue.one);
    expect(fifo.almostEmpty.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('a ready consumer keeps admission known while state is unknown',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final downstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final fifo = ReadyValidStorageQueue<Logic>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        storageDepth: 2);
    await fifo.build();
    unawaited(Simulator.run());

    // The queue is never reset, so every stage's occupancy is unknown.
    reset.inject(0);
    upstream.valid.inject(0);
    upstream.data.inject(0);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(downstream.valid.value.isValid, isFalse);
    expect(upstream.ready.value, LogicValue.one);

    await Simulator.endSimulation();
  });

  test('uses a synchronous memory builder without changing FIFO ordering',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final downstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final fifo = ReadyValidStorageQueue<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      storageDepth: 4,
      outputBufferDepth: 0,
      storageImplementation:
          readyValidSynchronousMemoryStorageQueueImplementation(
        memoryFunctor: synchronousRegisterFileFunctor,
        readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
      ),
    );
    expect(fifo.capacity, 5);
    expect(fifo.minimumOutputLatency, 2);
    final memoryContract =
        fifo.storageBinding.contract.detailsAs<SynchronousMemoryContract>();
    expect(memoryContract?.readLatency, 1);
    expect(memoryContract?.writeLatency, 0);
    expect(fifo.storageBinding.identity, 'synchronous_registers_O1_UreadFirst');
    await fifo.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream
      ..valid.inject(1)
      ..data.inject(0x11);
    await clk.nextPosedge;
    upstream.data.inject(0x22);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    await clk.nextPosedge;

    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0x11);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    downstream.ready.inject(0);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0x22);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('read-ahead retains ordered synchronous responses while stalled',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final downstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final fifo = ReadyValidStorageQueue<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      storageDepth: 4,
      requestedStorageLatency: 2,
      outputBufferDepth: 0,
      storageImplementation:
          readyValidSynchronousMemoryStorageQueueImplementation(
        memoryFunctor: synchronousRegisterFileFunctor,
        readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
        maximumOutstandingReads: 2,
      ),
    );
    expect(fifo.capacity, 6);
    expect(fifo.minimumOutputLatency, 3);
    await fifo.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream
      ..valid.inject(1)
      ..data.inject(0x11);
    await clk.nextPosedge;
    upstream.data.inject(0x22);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    await clk.nextPosedge;
    await clk.nextPosedge;
    await clk.nextPosedge;

    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0x11);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0x22);
    await Simulator.endSimulation();
  });

  test('flush discards retained memory and front-buffer entries', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final flush = Logic();
    final upstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final downstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final fifo = ReadyValidStorageQueue<Logic>(
      clk: clk,
      reset: reset,
      flush: flush,
      upstream: upstream,
      downstream: downstream,
      storageDepth: 2,
    );
    await fifo.build();
    unawaited(Simulator.run());

    reset.inject(1);
    flush.inject(0);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    upstream
      ..valid.inject(1)
      ..data.inject(0x5a);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    await clk.nextPosedge;
    await clk.nextPosedge;
    expect(fifo.occupancy.value.toInt(), 1);
    expect(downstream.valid.value, LogicValue.one);

    flush.inject(1);
    await clk.nextPosedge;
    flush.inject(0);
    await clk.nextPosedge;
    expect(fifo.occupancy.value.toInt(), 0);
    expect(fifo.empty.value, LogicValue.one);
    expect(downstream.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('flush is an admission barrier for a concurrent upstream item',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final flush = Logic();
    final upstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final downstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final fifo = ReadyValidStorageQueue<Logic>(
      clk: clk,
      reset: reset,
      flush: flush,
      upstream: upstream,
      downstream: downstream,
      storageDepth: 2,
    );
    await fifo.build();
    unawaited(Simulator.run());

    reset.inject(1);
    flush.inject(0);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    // Retain an old item first, then present a distinct new item while flush
    // is asserted. The FIFO must not acknowledge an item it is about to drop.
    upstream.data.inject(0x5a);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.data.inject(0xa5);
    flush.inject(1);
    await clk.nextNegedge;
    expect(upstream.ready.value, LogicValue.zero,
        reason: 'Flush must prevent a destructive input handshake.');
    await clk.nextPosedge;
    flush.inject(0);
    upstream.valid.inject(0);
    await clk.nextPosedge;

    expect(fifo.empty.value, LogicValue.one);
    expect(fifo.occupancy.value.toInt(), 0);
    expect(downstream.valid.value, LogicValue.zero,
        reason: 'Both the retained and flush-concurrent values are discarded.');
    await Simulator.endSimulation();
  });

  test('flush resets synchronous-memory read scheduling', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final flush = Logic();
    final upstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final downstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final fifo = ReadyValidStorageQueue<Logic>(
      clk: clk,
      reset: reset,
      flush: flush,
      upstream: upstream,
      downstream: downstream,
      storageDepth: 4,
      outputBufferDepth: 0,
      storageImplementation:
          readyValidSynchronousMemoryStorageQueueImplementation(
        memoryFunctor: synchronousRegisterFileFunctor,
        readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
      ),
    );
    await fifo.build();
    unawaited(Simulator.run());

    reset.inject(1);
    flush.inject(0);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream
      ..valid.inject(1)
      ..data.inject(0x11);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    flush.inject(1);
    await clk.nextPosedge;
    flush.inject(0);

    upstream
      ..valid.inject(1)
      ..data.inject(0x22);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    await clk.nextPosedge;
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0x22);
    await Simulator.endSimulation();
  });

  test('constructs with a sparse software memory model', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final downstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final fifo = ReadyValidStorageQueue<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      storageDepth: 64,
      outputBufferDepth: 0,
      storageImplementation:
          readyValidSynchronousMemoryStorageQueueImplementation(
        memoryConfiguration:
            const MemoryConfiguration(backing: MemoryBacking.model),
        readUnderWrite: SynchronousRamReadUnderWrite.writeFirst,
      ),
    );
    await fifo.build();
  });
}
