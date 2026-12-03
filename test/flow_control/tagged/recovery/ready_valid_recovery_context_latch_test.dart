// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_recovery_context_latch_test.dart
// Tests for Ready Valid Recovery Context Latch.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/completion/precise_commit.dart';
import 'package:rohd_hcl/src/flow_control/tagged/recovery/ready_valid_recovery_context_latch.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('retains accepted recovery context until clear', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final clear = Logic();
    final start = ReadyAndValidInterface(_context('start'));
    final trigger = ReadyAndValidInterface(Logic(name: 'trigger'));
    final latch = ReadyValidRecoveryContextLatch(
      clk: clk,
      reset: reset,
      clear: clear,
      start: start,
      trigger: trigger,
    );
    await latch.build();
    unawaited(Simulator.run());

    reset.inject(1);
    clear.inject(0);
    start.valid.inject(0);
    trigger.ready.inject(1);
    _injectContext(start.data, checkpoint: 2, target: 0x1000);
    await clk.nextPosedge;
    reset.inject(0);

    start.valid.inject(1);
    await clk.nextPosedge;
    start.valid.inject(0);
    _injectContext(start.data, checkpoint: 1, target: 0x2000);
    await clk.nextNegedge;
    expect(latch.busy.value, LogicValue.one);
    expect(latch.activeContext.checkpoint.value.toInt(), 2);
    expect(latch.activeContext.redirectTarget.value.toInt(), 0x1000);
    expect(start.ready.value, LogicValue.zero);

    clear.inject(1);
    await clk.nextPosedge;
    clear.inject(0);
    await clk.nextNegedge;
    expect(latch.busy.value, LogicValue.zero);
    expect(start.ready.value, LogicValue.one);
    await Simulator.endSimulation();
  });
}

SpeculativeRecoveryContext _context(String name) => SpeculativeRecoveryContext(
      checkpointWidth: 2,
      orderTagWidth: 6,
      addressWidth: 32,
      causeWidth: 6,
      name: name,
    );

void _injectContext(SpeculativeRecoveryContext context,
    {required int checkpoint, required int target}) {
  context.checkpointValid.inject(1);
  context.checkpoint.inject(checkpoint);
  context.retainedTail.inject(9);
  context.redirectTarget.inject(target);
  context.cause.inject(3);
  context.trapValue.inject(0);
  context.trap.inject(0);
  context.interrupt.inject(0);
}
