// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// read_response_buffer_test.dart
// Tests raw synchronous-memory response buffering.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('retains a raw response while downstream stalls', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final responseValid = Logic();
    final responseData = Logic(width: 16);
    final downstream = ReadyAndValidInterface<Logic>(Logic(width: 16));
    final buffer = SingleEntryMemoryReadResponseBuffer<Logic>(
      clk: clk,
      reset: reset,
      responseValid: responseValid,
      responseData: responseData,
      downstream: downstream,
    );
    await buffer.build();
    unawaited(Simulator.run());

    reset.put(1);
    responseValid.put(0);
    downstream.ready.put(0);
    await clk.nextPosedge;
    reset.put(0);
    expect(buffer.responseReady.value, LogicValue.one);

    responseData.put(0xbeef);
    responseValid.put(1);
    await clk.nextPosedge;
    responseValid.put(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0xbeef);
    expect(buffer.responseReady.value, LogicValue.zero);

    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0xbeef);

    downstream.ready.put(1);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.zero);
    expect(buffer.responseReady.value, LogicValue.one);
    await Simulator.endSimulation();
  });
}
