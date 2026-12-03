// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// grouped_bipartite_arbiter_test.dart
// Tests legal matching across grouped requester lanes.
//
// 2026 September 8
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('all request matrices grant at most one lane per group and output',
      () async {
    const groupSizes = [2, 2];
    const requesterCount = 4;
    const outputCount = 2;
    const matrixWidth = requesterCount * outputCount;
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requests = Logic(width: matrixWidth);
    final committed = Logic(width: matrixWidth);
    final arbiter = GroupedBipartiteArbiter(
      clk: clk,
      reset: reset,
      requests: requests,
      committed: committed,
      groupSizes: groupSizes,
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
      expect(grantValue & ~requestValue, 0);

      for (var group = 0; group < groupSizes.length; group++) {
        final firstRequester =
            groupSizes.take(group).fold(0, (sum, size) => sum + size);
        var groupGrant = 0;
        for (var requester = firstRequester;
            requester < firstRequester + groupSizes[group];
            requester++) {
          groupGrant |= (grantValue >> (requester * outputCount)) &
              ((1 << outputCount) - 1);
        }
        expect(groupGrant == 0 || (groupGrant & (groupGrant - 1)) == 0, isTrue,
            reason: 'group $group received multiple output grants for '
                'request matrix $requestValue.');
      }

      for (var output = 0; output < outputCount; output++) {
        var outputGrant = 0;
        for (var requester = 0; requester < requesterCount; requester++) {
          outputGrant |=
              ((grantValue >> (requester * outputCount + output)) & 1) <<
                  requester;
        }
        expect(
            outputGrant == 0 || (outputGrant & (outputGrant - 1)) == 0, isTrue,
            reason: 'output $output received multiple requester grants for '
                'request matrix $requestValue.');
      }
    }
    await Simulator.endSimulation();
  });

  test('round-robin group acceptance advances only on commit', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requests = Logic(width: 2);
    final committed = Logic(width: 2);
    final arbiter = GroupedBipartiteArbiter(
      clk: clk,
      reset: reset,
      requests: requests,
      committed: committed,
      groupSizes: const [1],
      outputCount: 2,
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
    await clk.nextNegedge;
    expect(arbiter.grant.value.toInt(), 1);

    await clk.nextPosedge;
    expect(arbiter.grant.value.toInt(), 1);
    committed.inject(1);
    await clk.nextPosedge;
    committed.inject(0);
    await clk.nextNegedge;
    expect(arbiter.grant.value.toInt(), 2);
    await Simulator.endSimulation();
  });
}
