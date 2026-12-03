// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_width_adapter_test.dart
// Tests protocol-neutral counted framed ready/valid width conversion.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('packer zero-pads a final partial beat and records its lane count',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<Frame<Logic>>(
        Frame(Logic(name: 'narrow', width: 8)));
    final downstream = ReadyValidInterface<CountedFrame<Logic>>(
        CountedFrame(Logic(name: 'wide', width: 16), countWidth: 2));
    final packer = ReadyValidFramePacker(
        clk: clk, reset: reset, upstream: upstream, downstream: downstream);
    await packer.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    for (final (value, last) in [(0x11, 0), (0x22, 0)]) {
      upstream.data.data.inject(value);
      upstream.data.last.inject(last);
      upstream.valid.inject(1);
      await clk.nextPosedge;
    }
    upstream.valid.inject(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.data.value, LogicValue.ofInt(0x2211, 16));
    expect(downstream.data.validElements.value, LogicValue.ofInt(2, 2));
    expect(downstream.data.last.value, LogicValue.zero);

    downstream.ready.inject(1);
    await clk.nextPosedge;
    downstream.ready.inject(0);
    upstream.data.data.inject(0x33);
    upstream.data.last.inject(1);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(downstream.data.data.value, LogicValue.ofInt(0x0033, 16));
    expect(downstream.data.validElements.value, LogicValue.ofInt(1, 2));
    expect(downstream.data.last.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('unpacker emits exactly the counted lanes and preserves last', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<CountedFrame<Logic>>(
        CountedFrame(Logic(name: 'wide', width: 16), countWidth: 2));
    final downstream = ReadyValidInterface<Frame<Logic>>(
        Frame(Logic(name: 'narrow', width: 8)));
    final unpacker = ReadyValidFrameUnpacker(
        clk: clk, reset: reset, upstream: upstream, downstream: downstream);
    await unpacker.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    upstream.data.data.inject(0x2211);
    upstream.data.validElements.inject(2);
    upstream.data.last.inject(1);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(downstream.data.data.value, LogicValue.ofInt(0x11, 8));
    expect(downstream.data.last.value, LogicValue.zero);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.data.data.value, LogicValue.ofInt(0x22, 8));
    expect(downstream.data.last.value, LogicValue.one);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });
}
