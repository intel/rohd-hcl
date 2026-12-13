// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_round_robin_mux_test.dart
// Tests transfer-gated fair ready/valid round-robin arbitration.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('holds priority while stalled then rotates only on transfers', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstreams = List.generate(
        3, (_) => ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'data')));
    final downstream =
        ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final mux = ReadyValidRoundRobinMux<Logic>(
        clk: clk, reset: reset, upstreams: upstreams, downstream: downstream);
    await mux.build();
    unawaited(Simulator.run());

    reset.inject(1);
    downstream.ready.inject(0);
    for (var index = 0; index < upstreams.length; index++) {
      upstreams[index].valid.inject(0);
      upstreams[index].data.inject(0x10 + index);
    }
    await clk.nextPosedge;
    reset.inject(0);

    for (final upstream in upstreams) {
      upstream.valid.inject(1);
    }
    for (var cycle = 0; cycle < 3; cycle++) {
      await clk.nextPosedge;
      expect(mux.grant.previousValue, LogicValue.ofInt(1, 3));
      expect(downstream.data.previousValue, LogicValue.ofInt(0x10, 8));
    }

    downstream.ready.inject(1);
    for (final expected in [0, 1, 2, 0, 1, 2]) {
      await clk.nextPosedge;
      expect(mux.grant.previousValue, LogicValue.ofInt(1 << expected, 3));
      expect(
          downstream.data.previousValue, LogicValue.ofInt(0x10 + expected, 8));
      for (var index = 0; index < upstreams.length; index++) {
        expect(upstreams[index].ready.previousValue,
            index == expected ? LogicValue.one : LogicValue.zero);
      }
    }
    await Simulator.endSimulation();
  });
}
