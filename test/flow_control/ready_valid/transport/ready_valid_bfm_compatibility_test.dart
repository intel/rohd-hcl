// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_bfm_compatibility_test.dart
// Tests ready/valid verification components.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_vf/rohd_vf.dart';
import 'package:test/test.dart';

class _ReadyValidTest extends Test {
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final ready = Logic();
  final valid = Logic();
  final data = Logic(width: 8);
  final observed = FlowScoreboard<LogicValue, Never>.strict();

  late final ReadyValidChannelSourceAgent<Logic, LogicValue> transmitter;

  _ReadyValidTest() : super('readyValid') {
    final codec = LogicValueReadyValidChannelCodec<Logic>();
    transmitter = ReadyValidChannelSourceAgent<Logic, LogicValue>(
      'transmitter',
      this,
      clk: clk,
      reset: reset,
      ready: ready,
      valid: valid,
      data: data,
      codec: codec,
    );
    ReadyValidChannelSinkAgent(
      'receiver',
      this,
      clk: clk,
      reset: reset,
      ready: ready,
    );
    final monitor = ReadyValidChannelMonitor<Logic, LogicValue>(
      'monitor',
      this,
      clk: clk,
      reset: reset,
      ready: ready,
      valid: valid,
      data: data,
      codec: codec,
    );
    monitor.stream.listen((packet) {
      observed.observe(packet.payload,
          cycle: packet.cycle!, endpoint: 'monitor');
    });
  }

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));
    final objection = phase.raiseObjection('ready/valid transfer');
    reset.inject(1);
    await clk.waitCycles(2);
    reset.inject(0);
    observed.expectAll([LogicValue.ofInt(0x5a, 8)]);
    transmitter.sequencer.add(ReadyValidChannelItem(LogicValue.ofInt(0x5a, 8)));
    for (var cycle = 0;
        cycle < 10 && observed.verifyComplete().isNotEmpty;
        cycle++) {
      await clk.nextPosedge;
    }
    objection.drop();
  }

  @override
  void check() {
    expect(observed.failures, isEmpty);
    expect(observed.verifyComplete(), isEmpty);
  }
}

void main() {
  tearDown(Test.reset);

  test('ready-valid BFM transfers a payload', () async {
    Simulator.setMaxSimTime(1000);
    await _ReadyValidTest().start();
  });
}
