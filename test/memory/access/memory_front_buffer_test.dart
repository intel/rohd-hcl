// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_front_buffer_test.dart
// Tests elastic buffering of unbackpressured memory responses.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('retains ordered responses across two elastic stages', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final responseValid = Logic();
    final responseData = Logic(width: 8);
    final downstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final buffer = MemoryReadResponseBuffer<Logic>(
      clk: clk,
      reset: reset,
      responseValid: responseValid,
      responseData: responseData,
      downstream: downstream,
      depth: 2,
    );
    await buffer.build();
    unawaited(Simulator.run());

    reset.put(1);
    responseValid.put(0);
    downstream.ready.put(0);
    await clk.nextPosedge;
    reset.put(0);

    responseData.put(0x12);
    responseValid.put(1);
    await clk.nextPosedge;
    responseData.put(0x34);
    await clk.nextPosedge;
    responseValid.put(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0x12);
    expect(buffer.responseReady.value, LogicValue.zero);

    downstream.ready.put(1);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0x34);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });
}
