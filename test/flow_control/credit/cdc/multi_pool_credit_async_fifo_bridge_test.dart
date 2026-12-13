// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_pool_credit_async_fifo_bridge_test.dart
// Independent-clock NoC virtual-channel credit bridge coverage.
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

  test('crosses independent NoC virtual channels with attributed returns',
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
    final bridge = MultiPoolCreditAsyncFifoBridge<Logic>(
        writeClk: writeClk,
        readClk: readClk,
        writeReset: writeReset,
        readReset: readReset,
        upstream: upstream,
        downstreams: downstreams,
        depthPerPool: 2,
        poolDepths: [2, 4],
        returnDepths: [2, 4]);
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

    // VC0 fills its shallow FIFO; VC1 remains independently writable.
    for (final value in [0x10, 0x11]) {
      upstream.pool.inject(0);
      upstream.data.inject(value);
      upstream.valid.inject(1);
      await writeClk.nextPosedge;
      expect(bridge.overflow.previousValue, LogicValue.zero);
    }
    upstream.data.inject(0x12);
    await writeClk.nextPosedge;
    expect(bridge.overflow.previousValue, LogicValue.one);
    for (final value in [0x20, 0x21]) {
      upstream.pool.inject(1);
      upstream.data.inject(value);
      await writeClk.nextPosedge;
      expect(bridge.overflow.previousValue, LogicValue.zero);
    }
    upstream.valid.inject(0);

    await readClk.waitCycles(5);
    for (final downstream in downstreams) {
      downstream.ready.inject(1);
    }
    final returned = [0, 0];
    final returnMonitor = () async {
      for (var index = 0; index < 10; index++) {
        await writeClk.nextPosedge;
        final creditReturn = upstream.creditReturn.previousValue!.toInt();
        for (var pool = 0; pool < returned.length; pool++) {
          returned[pool] += (creditReturn >> pool) & 1;
        }
      }
    }();
    final observed = [<int>[], <int>[]];
    for (var index = 0; index < 4; index++) {
      await readClk.nextPosedge;
      for (var pool = 0; pool < downstreams.length; pool++) {
        if (downstreams[pool].valid.previousValue == LogicValue.one) {
          observed[pool].add(downstreams[pool].data.previousValue!.toInt());
        }
      }
    }
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    expect(observed, [
      [0x10, 0x11],
      [0x20, 0x21]
    ]);
    await returnMonitor;
    expect(returned, [2, 2]);
    expect(
        bridge.downstreams.every((downstream) =>
            downstream.contract == ReadyValidContract.irrevocable),
        isTrue);
  });
}
