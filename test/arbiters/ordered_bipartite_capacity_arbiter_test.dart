// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ordered_bipartite_capacity_arbiter_test.dart
// Tests ordered capacity-aware bipartite matching.
//
// 2026 September 8
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

int _crosspoint({
  required int lane,
  required int input,
  required int output,
  required int inputCount,
  required int outputCount,
}) =>
    lane * inputCount * outputCount + input * outputCount + output;

void main() {
  tearDown(Simulator.reset);

  test('grants capacity across ordered lane rounds', () async {
    final requests = Logic(width: 8);
    final committed = Logic(width: 8);
    final arbiter = OrderedBipartiteCapacityArbiter(
      clk: Logic(),
      reset: Logic(),
      requests: requests,
      committed: committed,
      inputCount: 2,
      outputCount: 2,
      capacity: 2,
      iterationCount: 2,
    );
    await arbiter.build();

    var requestValue = LogicValue.ofInt(0, 8);
    for (final (lane, input, output) in [
      (0, 0, 0),
      (0, 1, 1),
      (1, 0, 1),
      (1, 1, 0),
    ]) {
      requestValue = requestValue.withSet(
        _crosspoint(
          lane: lane,
          input: input,
          output: output,
          inputCount: 2,
          outputCount: 2,
        ),
        LogicValue.one,
      );
    }
    requests.inject(requestValue);
    committed.inject(0);
    await Simulator.tick();

    expect(arbiter.grant.value, requestValue);
    expect(
      arbiter.inputGrantCounts.map((count) => count.value.toInt()),
      [2, 2],
    );
    expect(
      arbiter.outputGrantCounts.map((count) => count.value.toInt()),
      [2, 2],
    );
  });

  test('blocks later lanes when an earlier lane loses', () async {
    final requests = Logic(width: 8);
    final committed = Logic(width: 8);
    final arbiter = OrderedBipartiteCapacityArbiter(
      clk: Logic(),
      reset: Logic(),
      requests: requests,
      committed: committed,
      inputCount: 2,
      outputCount: 2,
      capacity: 2,
      iterationCount: 2,
    );
    await arbiter.build();

    var requestValue = LogicValue.ofInt(0, 8);
    for (final (lane, input, output) in [
      (0, 0, 0),
      (0, 1, 0),
      (1, 0, 1),
      (1, 1, 1),
    ]) {
      requestValue = requestValue.withSet(
        _crosspoint(
          lane: lane,
          input: input,
          output: output,
          inputCount: 2,
          outputCount: 2,
        ),
        LogicValue.one,
      );
    }
    requests.inject(requestValue);
    committed.inject(0);
    await Simulator.tick();

    expect(arbiter.inputGrantCounts[0].value.toInt(), 2);
    expect(arbiter.inputGrantCounts[1].value.toInt(), 0);
    expect(
      arbiter.grant.value[_crosspoint(
        lane: 1,
        input: 1,
        output: 1,
        inputCount: 2,
        outputCount: 2,
      )],
      LogicValue.zero,
    );
  });

  test('diagnoses transport commits that violate the granted prefix', () async {
    final requests = Logic(width: 8);
    final committed = Logic(width: 8);
    final arbiter = OrderedBipartiteCapacityArbiter(
      clk: Logic(),
      reset: Logic(),
      requests: requests,
      committed: committed,
      inputCount: 2,
      outputCount: 2,
      capacity: 2,
      iterationCount: 2,
    );
    await arbiter.build();

    requests.inject(0x69);
    committed.inject(
      LogicValue.ofInt(0, 8).withSet(
        _crosspoint(
          lane: 1,
          input: 0,
          output: 1,
          inputCount: 2,
          outputCount: 2,
        ),
        LogicValue.one,
      ),
    );
    await Simulator.tick();

    expect(arbiter.nonPrefixCommit.value[0], LogicValue.one);
    expect(arbiter.invalidCommit.value.toInt(), 0);
  });
}
