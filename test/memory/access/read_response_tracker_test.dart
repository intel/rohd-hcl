// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// read_response_tracker_test.dart
// Tests ordered metadata tracking for synchronous-memory responses.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('returns metadata in request order and cancels it on reset', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requestIssued = Logic();
    final requestMetadata = Logic(width: 8);
    final responseValid = Logic();
    final tracker = ReadResponseTracker(
      clk: clk,
      reset: reset,
      requestIssued: requestIssued,
      requestMetadata: requestMetadata,
      responseValid: responseValid,
      maximumOutstanding: 2,
    );
    await tracker.build();
    unawaited(Simulator.run());

    reset.put(1);
    requestIssued.put(0);
    responseValid.put(0);
    await clk.nextPosedge;
    reset.put(0);

    requestMetadata.put(0x21);
    requestIssued.put(1);
    await clk.nextPosedge;
    requestMetadata.put(0x43);
    await clk.nextPosedge;
    requestIssued.put(0);
    expect(tracker.outstanding.value.toInt(), 2);

    responseValid.put(1);
    expect(tracker.trackedResponseValid.value, LogicValue.one);
    expect(tracker.responseMetadata.value.toInt(), 0x21);
    await clk.nextPosedge;
    expect(tracker.responseMetadata.value.toInt(), 0x43);
    await clk.nextPosedge;
    responseValid.put(0);
    expect(tracker.outstanding.value.toInt(), 0);

    requestMetadata.put(0x99);
    requestIssued.put(1);
    await clk.nextPosedge;
    requestIssued.put(0);
    reset.put(1);
    responseValid.put(1);
    expect(tracker.trackedResponseValid.value, LogicValue.zero);
    await clk.nextPosedge;
    reset.put(0);
    expect(tracker.outstanding.value.toInt(), 0);
    await Simulator.endSimulation();
  });
}
