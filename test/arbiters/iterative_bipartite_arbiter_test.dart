// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// iterative_bipartite_arbiter_test.dart
// Tests multi-iteration legal bipartite matching.
//
// 2026 September 8
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('a later iteration fills an output missed by the first pass', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requests = Logic(width: 6);
    final committed = Logic(width: 6);
    final arbiter = IterativeBipartiteArbiter(
      clk: clk,
      reset: reset,
      requests: requests,
      committed: committed,
      inputCount: 3,
      outputCount: 2,
      iterationCount: 2,
    );
    await arbiter.build();
    unawaited(Simulator.run());

    reset.inject(0);
    committed.inject(0);
    // Both outputs first nominate input 0. Input 0 accepts output 0, then the
    // second iteration matches output 1 with input 2.
    requests.inject(39);
    await Simulator.tick();

    expect(arbiter.firstIterationGrant.value.toInt(), 1);
    expect(arbiter.grant.value.toInt(), 33);
    expect(arbiter.matchedInputs.value.toInt(), 5);
    expect(arbiter.matchedOutputs.value.toInt(), 3);
    expect(arbiter.unmatchedInputs.value.toInt(), 2);
    expect(arbiter.unmatchedOutputs.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('every request matrix produces only legal grants', () async {
    const inputCount = 3;
    const outputCount = 3;
    const matrixWidth = inputCount * outputCount;
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requests = Logic(width: matrixWidth);
    final committed = Logic(width: matrixWidth);
    final arbiter = IterativeBipartiteArbiter(
      clk: clk,
      reset: reset,
      requests: requests,
      committed: committed,
      inputCount: inputCount,
      outputCount: outputCount,
      policy: IterativeBipartiteArbiterPolicy.iSlip,
    );
    await arbiter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    requests.inject(0);
    committed.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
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

  test('iSLIP priorities advance only for committed first-iteration matches',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requests = Logic(width: 4);
    final committed = Logic(width: 4);
    final arbiter = IterativeBipartiteArbiter(
      clk: clk,
      reset: reset,
      requests: requests,
      committed: committed,
      inputCount: 2,
      outputCount: 2,
      iterationCount: 2,
      policy: IterativeBipartiteArbiterPolicy.iSlip,
    );
    await arbiter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    requests.inject(0);
    committed.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    requests.inject(15);
    await Simulator.tick();
    expect(arbiter.firstIterationGrant.value.toInt(), 1);
    expect(arbiter.grant.value.toInt(), 9);

    await clk.nextPosedge;
    expect(arbiter.grant.value.toInt(), 9,
        reason: 'Uncommitted offers must not alter iSLIP priorities.');

    committed.inject(1);
    await clk.nextPosedge;
    committed.inject(0);
    await Simulator.tick();
    expect(arbiter.firstIterationGrant.value.toInt(), 6);
    expect(arbiter.grant.value.toInt(), 6);
    await Simulator.endSimulation();
  });

  test('iSLIP rotates a contended output after each committed transfer',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requests = Logic(width: 3);
    final committed = Logic(width: 3);
    final arbiter = IterativeBipartiteArbiter(
      clk: clk,
      reset: reset,
      requests: requests,
      committed: committed,
      inputCount: 3,
      outputCount: 1,
      policy: IterativeBipartiteArbiterPolicy.iSlip,
    );
    await arbiter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    requests.inject(0);
    committed.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    requests.inject(7);

    for (final expectedGrant in [1, 2, 4, 1]) {
      await Simulator.tick();
      expect(arbiter.grant.value.toInt(), expectedGrant);
      committed.inject(expectedGrant);
      await clk.nextPosedge;
      committed.inject(0);
    }
    await Simulator.endSimulation();
  });

  test('iSLIP rotates a contended input across outputs', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requests = Logic(width: 3);
    final committed = Logic(width: 3);
    final arbiter = IterativeBipartiteArbiter(
      clk: clk,
      reset: reset,
      requests: requests,
      committed: committed,
      inputCount: 1,
      outputCount: 3,
      policy: IterativeBipartiteArbiterPolicy.iSlip,
    );
    await arbiter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    requests.inject(0);
    committed.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    requests.inject(7);

    for (final expectedGrant in [1, 2, 4, 1]) {
      await Simulator.tick();
      expect(arbiter.grant.value.toInt(), expectedGrant);
      committed.inject(expectedGrant);
      await clk.nextPosedge;
      committed.inject(0);
    }
    await Simulator.endSimulation();
  });

  test('commit diagnostics reject ungranted crosspoints', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requests = Logic(width: 4);
    final committed = Logic(width: 4);
    final arbiter = IterativeBipartiteArbiter(
      clk: clk,
      reset: reset,
      requests: requests,
      committed: committed,
      inputCount: 2,
      outputCount: 2,
    );
    await arbiter.build();
    unawaited(Simulator.run());

    reset.inject(0);
    requests.inject(1);
    committed.inject(8);
    await Simulator.tick();
    expect(arbiter.grant.value.toInt(), 1);
    expect(arbiter.invalidCommit.value.toInt(), 8);
    await Simulator.endSimulation();
  });
}
