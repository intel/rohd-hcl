// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_fragmenter_test.dart
// Tests typed semantic transaction fragmentation.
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

  test('retains one transaction and emits indexed semantic fragments',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final fragmentCount = Logic(width: 2);
    final upstream =
        ReadyValidInterface<Logic>(Logic(name: 'request', width: 8));
    final downstream = ReadyValidInterface<Frame<Logic>>(
        Frame(Logic(name: 'fragment', width: 8)));
    final fragmenter = ReadyValidFragmenter<Logic, Logic>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        fragmentCount: fragmentCount,
        maximumFragments: 3,
        generatorName: 'test0',
        fragmentGenerator: (request, index) =>
            (request + index.zeroExtend(request.width))
                .getRange(0, request.width));
    await fragmenter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    fragmentCount.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.data.inject(0x40);
    fragmentCount.inject(3);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.data.value, LogicValue.ofInt(0x40, 8));
    expect(downstream.data.last.value, LogicValue.zero);

    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.data.data.value, LogicValue.ofInt(0x41, 8));
    expect(downstream.data.last.value, LogicValue.zero);
    await clk.nextPosedge;
    expect(downstream.data.data.value, LogicValue.ofInt(0x42, 8));
    expect(downstream.data.last.value, LogicValue.one);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });
}
