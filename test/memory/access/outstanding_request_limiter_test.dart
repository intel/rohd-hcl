// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// outstanding_request_limiter_test.dart
// Tests bounded admission for requests with unbackpressured responses.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('limits requests and permits response replacement', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requestRequested = Logic();
    final responseValid = Logic();
    final limiter = OutstandingRequestLimiter(
      clk: clk,
      reset: reset,
      requestRequested: requestRequested,
      responseValid: responseValid,
      maximumOutstanding: 1,
    );
    await limiter.build();
    unawaited(Simulator.run());

    reset.put(1);
    requestRequested.put(0);
    responseValid.put(0);
    await clk.nextPosedge;
    reset.put(0);
    expect(limiter.requestReady.value, LogicValue.one);

    requestRequested.put(1);
    expect(limiter.requestIssued.value, LogicValue.one);
    await clk.nextPosedge;
    expect(limiter.outstanding.value.toInt(), 1);
    expect(limiter.requestReady.value, LogicValue.zero);

    responseValid.put(1);
    expect(limiter.requestReady.value, LogicValue.one);
    expect(limiter.requestIssued.value, LogicValue.one);
    await clk.nextPosedge;
    expect(limiter.outstanding.value.toInt(), 1);
    expect(limiter.unexpectedResponse.value, LogicValue.zero);

    requestRequested.put(0);
    responseValid.put(1);
    await clk.nextPosedge;
    responseValid.put(0);
    expect(limiter.outstanding.value.toInt(), 0);
    expect(limiter.requestReady.value, LogicValue.one);

    responseValid.put(1);
    await clk.nextPosedge;
    expect(limiter.unexpectedResponse.previousValue, LogicValue.one);
    expect(limiter.outstanding.value.toInt(), 0);
    responseValid.put(0);
    await Simulator.endSimulation();
  });
}
