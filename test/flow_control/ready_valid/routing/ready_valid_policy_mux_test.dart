// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_policy_mux_test.dart
// Tests policy-injected ready/valid arbitration.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

ReadyValidInterface<Logic> _channel(String name) =>
    ReadyValidInterface<Logic>(Logic(name: name, width: 8),
        contract: ReadyValidContract.validThenReady);

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('occupancy scores select the fullest valid source', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final scores = [Logic(width: 3), Logic(width: 3), Logic(width: 3)];
    final upstreams = [_channel('in0'), _channel('in1'), _channel('in2')];
    final downstream = ReadyValidInterface<Logic>(
        Logic(name: 'output', width: 8),
        contract: ReadyValidContract.readyAndValid);
    final mux = ReadyValidPolicyMux<Logic>(
        clk: clk,
        reset: reset,
        upstreams: upstreams,
        downstream: downstream,
        policy: highestScoreArbitrationPolicy,
        policyInputs: scores);
    await mux.build();
    unawaited(Simulator.run());

    reset.inject(0);
    downstream.ready.inject(1);
    for (final (index, upstream) in upstreams.indexed) {
      upstream.valid.inject(1);
      upstream.data.inject(0x10 + index);
    }
    scores[0].inject(2);
    scores[1].inject(6);
    scores[2].inject(4);
    await clk.nextNegedge;
    expect(mux.grant.value, LogicValue.ofInt(2, 3));
    expect(downstream.data.value, LogicValue.ofInt(0x11, 8));
    expect(upstreams[1].ready.value, LogicValue.one);
    expect(upstreams[0].ready.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('weighted-priority policy selects the highest configured weight',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstreams = [_channel('in0'), _channel('in1'), _channel('in2')];
    final downstream = ReadyValidInterface<Logic>(
        Logic(name: 'output', width: 8),
        contract: ReadyValidContract.readyAndValid);
    final mux = ReadyValidPolicyMux<Logic>(
        clk: clk,
        reset: reset,
        upstreams: upstreams,
        downstream: downstream,
        policy: weightedPriorityArbitrationPolicy([1, 3, 2]));
    await mux.build();
    unawaited(Simulator.run());

    reset.inject(0);
    downstream.ready.inject(1);
    for (final (index, upstream) in upstreams.indexed) {
      upstream.valid.inject(1);
      upstream.data.inject(0x20 + index);
    }
    await clk.nextNegedge;
    expect(mux.grant.value, LogicValue.ofInt(2, 3));
    expect(downstream.data.value, LogicValue.ofInt(0x21, 8));
    await Simulator.endSimulation();
  });
}
