// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// shared_pool_credit_async_fifo_bridge_test.dart
// Independent-clock shared-capacity credit bridge coverage.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.endSimulation();
    await Simulator.reset();
  });

  test('shares CDC capacity while returning each consumed pool credit',
      () async {
    final writeClk = SimpleClockGenerator(10).clk;
    final readClk = SimpleClockGenerator(14).clk;
    final writeReset = Logic();
    final readReset = Logic();
    final upstream = MultiPoolCreditInterface<Logic>(
        Logic(width: 8, name: 'flit'),
        poolCount: 2);
    final downstreams = List.generate(
        2, (_) => ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'flit')));
    final bridge = SharedPoolCreditAsyncFifoBridge<Logic>(
        writeClk: writeClk,
        readClk: readClk,
        writeReset: writeReset,
        readReset: readReset,
        upstream: upstream,
        downstreams: downstreams,
        depth: 2,
        returnDepth: 2);
    await bridge.build();
    unawaited(Simulator.run());

    writeReset.inject(1);
    readReset.inject(1);
    upstream.valid.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await writeClk.waitCycles(2);
    writeReset.inject(0);
    readReset.inject(0);
    await writeClk.waitCycles(3);

    // Pool 0 consumes both shared entries; pool 1 cannot bypass full capacity.
    for (final value in [0x10, 0x11]) {
      upstream.pool.inject(0);
      upstream.data.inject(value);
      upstream.valid.inject(1);
      await writeClk.nextPosedge;
      expect(bridge.overflow.previousValue, LogicValue.zero);
    }
    upstream.pool.inject(1);
    upstream.data.inject(0x20);
    await writeClk.nextPosedge;
    expect(bridge.overflow.previousValue, LogicValue.one);
    upstream.valid.inject(0);

    await readClk.waitCycles(5);
    downstreams[0].ready.inject(1);
    final returned = [0, 0];
    final returnMonitor = () async {
      for (var index = 0; index < 22; index++) {
        await writeClk.nextPosedge;
        final creditReturn = upstream.creditReturn.previousValue!.toInt();
        for (var pool = 0; pool < returned.length; pool++) {
          returned[pool] += (creditReturn >> pool) & 1;
        }
      }
    }();
    final observed = <int>[];
    for (var index = 0; index < 2; index++) {
      await readClk.nextPosedge;
      expect(downstreams[0].valid.previousValue, LogicValue.one);
      observed.add(downstreams[0].data.previousValue!.toInt());
    }
    downstreams[0].ready.inject(0);
    expect(observed, [0x10, 0x11]);

    // The synchronized read pointer reopens shared capacity for pool 1.
    await writeClk.waitCycles(4);
    upstream.pool.inject(1);
    upstream.data.inject(0x20);
    upstream.valid.inject(1);
    await writeClk.nextPosedge;
    expect(bridge.overflow.previousValue, LogicValue.zero);
    upstream.valid.inject(0);
    await readClk.waitCycles(4);
    downstreams[1].ready.inject(1);
    await readClk.nextPosedge;
    expect(downstreams[1].valid.previousValue, LogicValue.one);
    expect(downstreams[1].data.previousValue, LogicValue.ofInt(0x20, 8));
    downstreams[1].ready.inject(0);

    await returnMonitor;
    expect(returned, [2, 1]);
    expect(
        bridge.downstreams.every((downstream) =>
            downstream.contract == ReadyValidContract.irrevocable),
        isTrue);
  });

  test('drains a ready pool while another pool remains stalled', () async {
    final writeClk = SimpleClockGenerator(10).clk;
    final readClk = SimpleClockGenerator(14).clk;
    final writeReset = Logic();
    final readReset = Logic();
    final upstream = MultiPoolCreditInterface<Logic>(
        Logic(width: 8, name: 'flit'),
        poolCount: 2);
    final downstreams = List.generate(
        2, (_) => ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'flit')));
    final bridge = SharedPoolCreditAsyncFifoBridge<Logic>(
        writeClk: writeClk,
        readClk: readClk,
        writeReset: writeReset,
        readReset: readReset,
        upstream: upstream,
        downstreams: downstreams,
        depth: 2,
        returnDepth: 2);
    await bridge.build();
    unawaited(Simulator.run());

    writeReset.inject(1);
    readReset.inject(1);
    upstream.valid.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await writeClk.waitCycles(2);
    writeReset.inject(0);
    readReset.inject(0);
    await writeClk.waitCycles(3);

    for (final (pool, value) in [(0, 0x10), (1, 0x20)]) {
      upstream.pool.inject(pool);
      upstream.data.inject(value);
      upstream.valid.inject(1);
      await writeClk.nextPosedge;
      expect(bridge.overflow.previousValue, LogicValue.zero);
    }
    upstream.valid.inject(0);

    await readClk.waitCycles(5);
    expect(downstreams[0].valid.value, LogicValue.one);
    downstreams[1].ready.inject(1);
    await readClk.nextPosedge;
    expect(downstreams[1].valid.previousValue, LogicValue.one);
    expect(downstreams[1].data.previousValue, LogicValue.ofInt(0x20, 8));
    downstreams[1].ready.inject(0);

    downstreams[0].ready.inject(1);
    await readClk.nextPosedge;
    expect(downstreams[0].valid.previousValue, LogicValue.one);
    expect(downstreams[0].data.previousValue, LogicValue.ofInt(0x10, 8));
  });

  test('returns simultaneous pool consumptions without losing attribution',
      () async {
    final writeClk = SimpleClockGenerator(10).clk;
    final readClk = SimpleClockGenerator(14).clk;
    final writeReset = Logic();
    final readReset = Logic();
    final upstream = MultiPoolCreditInterface<Logic>(
        Logic(width: 8, name: 'flit'),
        poolCount: 2);
    final downstreams = List.generate(
        2, (_) => ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'flit')));
    final bridge = SharedPoolCreditAsyncFifoBridge<Logic>(
        writeClk: writeClk,
        readClk: readClk,
        writeReset: writeReset,
        readReset: readReset,
        upstream: upstream,
        downstreams: downstreams,
        depth: 2,
        returnDepth: 2);
    await bridge.build();
    unawaited(Simulator.run());

    writeReset.inject(1);
    readReset.inject(1);
    upstream.valid.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await writeClk.waitCycles(2);
    writeReset.inject(0);
    readReset.inject(0);
    await writeClk.waitCycles(3);

    for (final (pool, value) in [(0, 0x10), (1, 0x20)]) {
      upstream.pool.inject(pool);
      upstream.data.inject(value);
      upstream.valid.inject(1);
      await writeClk.nextPosedge;
      expect(bridge.overflow.previousValue, LogicValue.zero);
    }
    upstream.valid.inject(0);

    await readClk.waitCycles(5);
    for (final downstream in downstreams) {
      downstream.ready.inject(1);
    }
    await readClk.nextPosedge;
    expect(downstreams[0].valid.previousValue, LogicValue.one);
    expect(downstreams[1].valid.previousValue, LogicValue.one);
    expect(downstreams[0].data.previousValue, LogicValue.ofInt(0x10, 8));
    expect(downstreams[1].data.previousValue, LogicValue.ofInt(0x20, 8));
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }

    var sawCombinedReturn = false;
    final returned = [0, 0];
    for (var cycle = 0; cycle < 12; cycle++) {
      await writeClk.nextPosedge;
      final returnVector = upstream.creditReturn.previousValue!.toInt();
      sawCombinedReturn |= returnVector == 3;
      for (var pool = 0; pool < returned.length; pool++) {
        returned[pool] += (returnVector >> pool) & 1;
      }
    }
    expect(sawCombinedReturn, isTrue);
    expect(returned, [1, 1]);

    for (final (pool, value) in [(0, 0x30), (1, 0x40)]) {
      upstream.pool.inject(pool);
      upstream.data.inject(value);
      upstream.valid.inject(1);
      await writeClk.nextPosedge;
      expect(bridge.overflow.previousValue, LogicValue.zero);
    }
    upstream.valid.inject(0);
  });

  test('holds egress traffic while the reverse return FIFO is full', () async {
    final writeClk = SimpleClockGenerator(100).clk;
    final readClk = SimpleClockGenerator(10).clk;
    final writeReset = Logic();
    final readReset = Logic();
    final upstream = MultiPoolCreditInterface<Logic>(
        Logic(width: 8, name: 'flit'),
        poolCount: 2);
    final downstreams = List.generate(
        2, (_) => ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'flit')));
    final bridge = SharedPoolCreditAsyncFifoBridge<Logic>(
        writeClk: writeClk,
        readClk: readClk,
        writeReset: writeReset,
        readReset: readReset,
        upstream: upstream,
        downstreams: downstreams,
        depth: 4,
        returnDepth: 2);
    await bridge.build();
    unawaited(Simulator.run());

    writeReset.inject(1);
    readReset.inject(1);
    upstream.valid.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await writeClk.waitCycles(2);
    writeReset.inject(0);
    readReset.inject(0);
    await writeClk.waitCycles(3);

    for (final value in [0x10, 0x11, 0x12]) {
      upstream.pool.inject(0);
      upstream.data.inject(value);
      upstream.valid.inject(1);
      await writeClk.nextPosedge;
      expect(bridge.overflow.previousValue, LogicValue.zero);
    }
    upstream.valid.inject(0);

    await readClk.waitCycles(5);
    downstreams[0].ready.inject(1);
    final initiallyObserved = <int>[];
    for (var index = 0; index < 2; index++) {
      await readClk.nextPosedge;
      expect(downstreams[0].valid.previousValue, LogicValue.one);
      initiallyObserved.add(downstreams[0].data.previousValue!.toInt());
    }
    expect(initiallyObserved, [0x10, 0x11]);

    // The third payload must not be accepted without storage for its return.
    await readClk.nextPosedge;
    expect(downstreams[0].valid.previousValue, LogicValue.zero);

    // Once the slow write clock drains reverse events, egress resumes.
    await writeClk.waitCycles(2);
    LogicValue? resumedValue;
    for (var cycle = 0; cycle < 30; cycle++) {
      await readClk.nextPosedge;
      if (downstreams[0].valid.previousValue == LogicValue.one) {
        resumedValue = downstreams[0].data.previousValue;
        break;
      }
    }
    expect(resumedValue, LogicValue.ofInt(0x12, 8));
  });

  test('common reset flushes shared CDC state and reprovisions credits',
      () async {
    final writeClk = SimpleClockGenerator(10).clk;
    final readClk = SimpleClockGenerator(14).clk;
    final writeReset = Logic();
    final readReset = Logic();
    final upstream = MultiPoolCreditInterface<Logic>(
        Logic(width: 8, name: 'flit'),
        poolCount: 2);
    final downstreams = List.generate(
        2, (_) => ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'flit')));
    final bridge = SharedPoolCreditAsyncFifoBridge<Logic>(
        writeClk: writeClk,
        readClk: readClk,
        writeReset: writeReset,
        readReset: readReset,
        upstream: upstream,
        downstreams: downstreams,
        depth: 2,
        returnDepth: 2);
    final debit = Logic(width: 2);
    debit <=
        List.generate(
                2,
                (pool) =>
                    upstream.valid &
                    ~bridge.overflow &
                    upstream.pool.eq(Const(pool, width: upstream.pool.width)))
            .rconcat();
    final checker = CreditChannelChecker('sharedCdcChecker', null,
        clk: writeClk,
        reset: writeReset,
        reinitializationResets: [readReset],
        debit: debit,
        creditReturn: upstream.creditReturn,
        configuration: CreditChannelCheckConfiguration.shared(
            poolCount: 2, initialCredits: 2, maximumCredits: 2),
        reportViolations: false);
    await bridge.build();
    unawaited(checker.run(Phase()));
    unawaited(Simulator.run());

    writeReset.inject(1);
    readReset.inject(1);
    upstream.valid.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await writeClk.waitCycles(2);
    writeReset.inject(0);
    readReset.inject(0);
    await writeClk.waitCycles(3);

    upstream.pool.inject(0);
    upstream.data.inject(0x10);
    upstream.valid.inject(1);
    await writeClk.nextPosedge;
    upstream.valid.inject(0);
    await readClk.waitCycles(4);
    expect(downstreams[0].valid.value, LogicValue.one);

    // Reset both domains together, then restart the external credit epoch.
    writeReset.inject(1);
    readReset.inject(1);
    await writeClk.waitCycles(2);
    writeReset.inject(0);
    readReset.inject(0);
    await writeClk.waitCycles(3);
    await readClk.waitCycles(4);
    expect(downstreams[0].valid.value, LogicValue.zero);

    upstream.pool.inject(1);
    upstream.data.inject(0x20);
    upstream.valid.inject(1);
    await writeClk.nextPosedge;
    expect(bridge.overflow.previousValue, LogicValue.zero);
    upstream.valid.inject(0);
    await readClk.waitCycles(4);
    downstreams[1].ready.inject(1);
    await readClk.nextPosedge;
    expect(downstreams[1].valid.previousValue, LogicValue.one);
    expect(downstreams[1].data.previousValue, LogicValue.ofInt(0x20, 8));
    await writeClk.waitCycles(4);
    expect(checker.sharedCredits, 2);
    expect(checker.violations, isEmpty);
  });
}
