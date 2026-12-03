// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_fifo_compatibility_test.dart
// Tests compatibility of the deprecated ready/valid FIFO component.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

// This test intentionally validates the deprecated FIFO compatibility API.
// ignore_for_file: deprecated_member_use_from_same_package

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Packet extends LogicStructure {
  Logic get data => elements.single;

  _Packet() : super([Logic(name: 'data', width: 8)], name: 'packet');

  _Packet._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _Packet clone({String? name}) => _Packet._clone(this, name: name);
}

void main() {
  tearDown(Simulator.reset);

  test('retains legacy default depth and full-cycle admission behavior',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<_Packet>(_Packet());
    final downstream = ReadyValidInterface<_Packet>(_Packet());
    final fifo = ReadyValidFifo<_Packet>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      depth: 2,
    );
    expect(fifo.depth, 2);

    await fifo.build();
    unawaited(Simulator.run());
    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.data.inject(0x11);
    await clk.nextPosedge;
    upstream.data.data.inject(0x22);
    await clk.nextPosedge;
    expect(upstream.ready.value, LogicValue.zero);

    upstream.data.data.inject(0x33);
    downstream.ready.inject(1);
    expect(upstream.ready.value, LogicValue.zero,
        reason: 'The legacy FIFO does not replace an item while full.');
    await clk.nextPosedge;
    expect(downstream.data.data.previousValue, LogicValue.ofInt(0x11, 8));

    upstream.valid.inject(0);
    expect(upstream.ready.value, LogicValue.one);
    await clk.nextPosedge;
    expect(downstream.data.data.previousValue, LogicValue.ofInt(0x22, 8));
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.zero);

    await Simulator.endSimulation();
  });
}
