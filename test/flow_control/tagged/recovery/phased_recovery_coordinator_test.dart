// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// phased_recovery_coordinator_test.dart
// Tests for Phased Recovery Coordinator.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('advances only after every participant acknowledges each phase',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final start = ReadyAndValidInterface<Logic>(Logic());
    final quiesced = Logic(width: 2);
    final canceled = Logic(width: 2);
    final restored = Logic(width: 2);
    final coordinator = PhasedRecoveryCoordinator(
        clk: clk,
        reset: reset,
        start: start,
        quiescedMask: quiesced,
        canceledMask: canceled,
        restoredMask: restored,
        participantCount: 2);
    await coordinator.build();
    unawaited(Simulator.run());

    reset.inject(1);
    start.valid.inject(0);
    quiesced.inject(0);
    canceled.inject(0);
    restored.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    start.valid.inject(1);
    await clk.nextPosedge;
    start.valid.inject(0);
    expect(coordinator.quiesce.value, LogicValue.one);

    quiesced.inject(1);
    await clk.nextPosedge;
    expect(coordinator.quiesce.value, LogicValue.one);
    quiesced.inject(3);
    await clk.nextPosedge;
    expect(coordinator.cancel.value, LogicValue.one);

    canceled.inject(3);
    await clk.nextPosedge;
    expect(coordinator.restore.value, LogicValue.one);
    restored.inject(3);
    await clk.nextPosedge;
    expect(coordinator.done.value, LogicValue.one);
    await clk.nextPosedge;
    expect(coordinator.busy.value, LogicValue.zero);
    await Simulator.endSimulation();
  });
}
