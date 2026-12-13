// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_recovery_barrier_test.dart
// Tests coordinated quiesce, recovery start, and acknowledged completion.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('coordinates participants and retains context through completion',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final request =
        ReadyAndValidInterface(Logic(name: 'recoveryRequest', width: 8));
    final participantReady = Logic(width: 2);
    final participantDone = Logic(width: 2);
    final participantFailed = Logic(width: 2);
    final completion =
        ReadyAndValidInterface(Logic(name: 'recoveryCompletion', width: 8));
    final barrier = ReadyValidRecoveryBarrier(
        clk: clk,
        reset: reset,
        request: request,
        participantReady: participantReady,
        participantDone: participantDone,
        participantFailed: participantFailed,
        completion: completion);
    await barrier.build();
    expect(barrier.dumpSystemVerilog(),
        contains('module ReadyValidRecoveryBarrier_'));
    unawaited(Simulator.run());

    reset.inject(1);
    request.valid.inject(0);
    request.data.inject(0);
    participantReady.inject(0);
    participantDone.inject(0);
    participantFailed.inject(0);
    completion.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    await clk.nextNegedge;
    participantFailed.inject(1);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(barrier.failedParticipants.value.toInt(), 0,
        reason: 'Idle participant status does not belong to a transaction.');
    participantFailed.inject(0);

    request
      ..valid.inject(1)
      ..data.inject(0x55);
    await clk.nextPosedge;
    await clk.nextNegedge;
    request.valid.inject(0);
    expect(barrier.quiesce.value, LogicValue.one);
    expect(barrier.busy.value, LogicValue.one);
    expect(barrier.context.value.toInt(), 0x55);

    participantReady.inject(1);
    participantFailed.inject(2);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(barrier.start.value, LogicValue.zero);
    expect(barrier.failedParticipants.value.toInt(), 2);

    participantReady.inject(3);
    await clk.nextPosedge;
    await clk.nextNegedge;
    participantFailed.inject(0);
    participantDone.inject(1);
    expect(barrier.start.value, LogicValue.zero,
        reason: 'Start pulses for exactly the readiness edge.');
    expect(barrier.active.value, LogicValue.one);
    expect(barrier.failedParticipants.value.toInt(), 2);

    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(barrier.active.value, LogicValue.one);
    expect(barrier.completedParticipants.value.toInt(), 1);
    participantDone.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(barrier.active.value, LogicValue.one);
    expect(barrier.completedParticipants.value.toInt(), 1,
        reason: 'A one-cycle done pulse remains accumulated.');
    participantDone.inject(2);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(barrier.active.value, LogicValue.zero);
    expect(completion.valid.value, LogicValue.one);
    expect(completion.data.value.toInt(), 0x55);
    expect(barrier.quiesce.value, LogicValue.one);
    expect(barrier.failedParticipants.value.toInt(), 2);

    participantFailed.inject(1);
    await clk.nextPosedge;
    await clk.nextNegedge;
    participantFailed.inject(0);
    expect(completion.valid.value, LogicValue.one);
    expect(completion.data.value.toInt(), 0x55,
        reason: 'Completion context remains stable while stalled.');
    expect(barrier.failedParticipants.value.toInt(), 3,
        reason:
            'Late participant failure remains visible until acknowledgement.');

    completion.ready.inject(1);
    await clk.nextPosedge;
    await clk.nextNegedge;
    completion.ready.inject(0);
    await Simulator.tick();
    expect(barrier.busy.value, LogicValue.zero);
    expect(barrier.quiesce.value, LogicValue.zero);
    expect(completion.valid.value, LogicValue.zero);
    expect(barrier.failedParticipants.value.toInt(), 0);
    await Simulator.endSimulation();
  });
}
