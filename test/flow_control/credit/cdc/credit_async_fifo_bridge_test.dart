// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_async_fifo_bridge_test.dart
// Independent-clock credit bridge integration test.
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
    await Simulator.reset();
  });

  test('returns one write-domain credit for every read-domain acceptance',
      () async {
    final writeClk = SimpleClockGenerator(10).clk;
    final readClk = SimpleClockGenerator(14).clk;
    final writeReset = Logic();
    final readReset = Logic();
    final upstream = CreditInterface<Logic>(Logic(width: 8, name: 'data'));
    final downstream =
        ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final bridge = CreditAsyncFifoBridge<Logic>(
        writeClk: writeClk,
        readClk: readClk,
        writeReset: writeReset,
        readReset: readReset,
        upstream: upstream,
        downstream: downstream,
        depth: 4,
        returnDepth: 2);
    await bridge.build();
    unawaited(Simulator.run());

    writeReset.inject(1);
    readReset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await writeClk.waitCycles(2);
    writeReset.inject(0);
    readReset.inject(0);
    await writeClk.waitCycles(3);

    for (final value in [0x11, 0x22]) {
      upstream.data.inject(value);
      upstream.valid.inject(1);
      await writeClk.nextPosedge;
      expect(bridge.overflow.previousValue, LogicValue.zero);
    }
    upstream.valid.inject(0);

    await readClk.waitCycles(4);
    final observed = <int>[];
    downstream.ready.inject(1);
    for (var index = 0; index < 2; index++) {
      await readClk.nextPosedge;
      expect(downstream.valid.previousValue, LogicValue.one);
      observed.add(downstream.data.previousValue!.toInt());
    }
    downstream.ready.inject(0);
    expect(observed, [0x11, 0x22]);

    var returnedCredits = 0;
    for (var index = 0; index < 8; index++) {
      await writeClk.nextPosedge;
      if (upstream.creditReturn.previousValue == LogicValue.one) {
        returnedCredits++;
      }
    }
    expect(returnedCredits, 2);
    expect(bridge.downstream.contract, ReadyValidContract.irrevocable);
    await Simulator.endSimulation();
  });
}
