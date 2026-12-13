// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_outstanding_window_test.dart
// Tests bounded outstanding ready/valid request admission.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('limits requests and allows same-cycle completion replacement',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final completionCount = Logic(width: 2);
    final upstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final downstream = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final window = ReadyValidOutstandingWindow<Logic>(
        clk: clk,
        reset: reset,
        completionCount: completionCount,
        upstream: upstream,
        downstream: downstream,
        maximumOutstanding: 2);
    await window.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(1);
    completionCount.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    await clk.nextPosedge;
    await clk.nextPosedge;
    expect(window.outstanding.value, LogicValue.ofInt(2, 2));
    expect(upstream.ready.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.zero);

    completionCount.inject(1);
    await clk.nextPosedge;
    expect(upstream.ready.previousValue, LogicValue.one);
    expect(downstream.valid.previousValue, LogicValue.one);
    expect(window.outstanding.value, LogicValue.ofInt(2, 2));

    upstream.valid.inject(0);
    completionCount.inject(3);
    await clk.nextPosedge;
    expect(window.outstanding.value, LogicValue.ofInt(0, 2));
    expect(window.invalidCompletion.previousValue, LogicValue.one);
    await Simulator.endSimulation();
  });
}
