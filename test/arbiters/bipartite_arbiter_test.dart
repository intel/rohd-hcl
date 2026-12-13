// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bipartite_arbiter_test.dart
// Tests legal bipartite request/grant matching.
//
// 2026 September 8
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('fixed-priority single pass produces a legal deterministic matching',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requests = Logic(width: 6);
    final committed = Logic(width: 6);
    final arbiter = BipartiteArbiter(
      clk: clk,
      reset: reset,
      requests: requests,
      committed: committed,
      inputCount: 3,
      outputCount: 2,
    );
    await arbiter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    requests.inject(0);
    committed.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    // Input 0 requests both outputs, input 1 requests output 0, and input 2
    // requests output 1. Both outputs nominate input 0; input 0 accepts output
    // 0, leaving output 1 unmatched in this separable single pass.
    requests.inject(39);
    await Simulator.tick();
    expect(arbiter.grant.value.toInt(), 1);
    expect(arbiter.matchedInputs.value.toInt(), 1);
    expect(arbiter.matchedOutputs.value.toInt(), 1);
    expect(arbiter.unmatchedInputs.value.toInt(), 6);
    expect(arbiter.unmatchedOutputs.value.toInt(), 2);

    committed.inject(2);
    await Simulator.tick();
    expect(arbiter.invalidCommit.value.toInt(), 2);
    await Simulator.endSimulation();
  });

  test('every fixed-priority request matrix produces only legal grants',
      () async {
    const inputCount = 3;
    const outputCount = 3;
    const matrixWidth = inputCount * outputCount;
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requests = Logic(width: matrixWidth);
    final committed = Logic(width: matrixWidth);
    final arbiter = BipartiteArbiter(
      clk: clk,
      reset: reset,
      requests: requests,
      committed: committed,
      inputCount: inputCount,
      outputCount: outputCount,
    );
    await arbiter.build();
    unawaited(Simulator.run());

    reset.inject(0);
    committed.inject(0);
    for (var requestValue = 0;
        requestValue < (1 << matrixWidth);
        requestValue++) {
      requests.inject(requestValue);
      await Simulator.tick();
      final grantValue = arbiter.grant.value.toInt();
      expect(grantValue & ~requestValue, 0,
          reason: 'request matrix $requestValue granted an absent request.');
      for (var input = 0; input < inputCount; input++) {
        final row =
            (grantValue >> (input * outputCount)) & ((1 << outputCount) - 1);
        expect(row == 0 || (row & (row - 1)) == 0, isTrue,
            reason: 'input $input received multiple grants for request matrix '
                '$requestValue.');
      }
      for (var output = 0; output < outputCount; output++) {
        var column = 0;
        for (var input = 0; input < inputCount; input++) {
          column |=
              ((grantValue >> (input * outputCount + output)) & 1) << input;
        }
        expect(column == 0 || (column & (column - 1)) == 0, isTrue,
            reason: 'output $output granted multiple inputs for request matrix '
                '$requestValue.');
      }
    }
    await Simulator.endSimulation();
  });

  test('round-robin state advances only after committed grants', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requests = Logic(width: 2);
    final committed = Logic(width: 2);
    final arbiter = BipartiteArbiter(
      clk: clk,
      reset: reset,
      requests: requests,
      committed: committed,
      inputCount: 2,
      outputCount: 1,
      policy: BipartiteArbiterPolicy.roundRobin,
    );
    await arbiter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    requests.inject(0);
    committed.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    requests.inject(3);
    await Simulator.tick();
    expect(arbiter.grant.value.toInt(), 1);
    await clk.nextPosedge;
    expect(arbiter.grant.value.toInt(), 1,
        reason: 'An uncommitted grant must not rotate policy state.');

    committed.inject(1);
    await clk.nextPosedge;
    committed.inject(0);
    expect(arbiter.grant.value.toInt(), 2);

    committed.inject(2);
    await clk.nextPosedge;
    committed.inject(0);
    expect(arbiter.grant.value.toInt(), 1);
    await Simulator.endSimulation();
  });

  test('grant matrix directly drives a ready valid crossbar', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requests = Logic(width: 4);
    final committed = Logic(width: 4);
    final upstreams = [
      ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'data')),
      ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'data')),
    ];
    final downstreams = [
      ReadyValidInterface<Logic>(Logic(width: 8, name: 'data')),
      ReadyValidInterface<Logic>(Logic(width: 8, name: 'data')),
    ];
    final arbiter = BipartiteArbiter(
      clk: clk,
      reset: reset,
      requests: requests,
      committed: committed,
      inputCount: 2,
      outputCount: 2,
    );
    final crossbar = ReadyValidCrossbar(
      upstreams: upstreams,
      downstreams: downstreams,
      grant: arbiter.grant,
    );
    await arbiter.build();
    await crossbar.build();
    unawaited(Simulator.run());

    reset.inject(1);
    requests.inject(0);
    committed.inject(0);
    for (final upstream in upstreams) {
      upstream
        ..valid.inject(0)
        ..data.inject(0);
    }
    for (final downstream in downstreams) {
      downstream.ready.inject(1);
    }
    await clk.nextPosedge;
    reset.inject(0);

    upstreams[0]
      ..valid.inject(1)
      ..data.inject(0xa0);
    upstreams[1]
      ..valid.inject(1)
      ..data.inject(0xb1);
    requests.inject(9);
    await Simulator.tick();
    expect(arbiter.grant.value.toInt(), 9);
    expect(downstreams[0].data.value.toInt(), 0xa0);
    expect(downstreams[1].data.value.toInt(), 0xb1);
    expect(downstreams[0].valid.value, LogicValue.one);
    expect(downstreams[1].valid.value, LogicValue.one);
    expect(upstreams[0].ready.value, LogicValue.one);
    expect(upstreams[1].ready.value, LogicValue.one);
    await Simulator.endSimulation();
  });
}
