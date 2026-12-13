// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// scheduled_frame_width_engines_test.dart
// Tests protocol-neutral scheduled frame packing and unpacking.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

CountedFrame<TypedLogicArray<Logic, LogicValue>> _typedFrame(
  int lanes,
  String name,
) =>
    CountedFrame<TypedLogicArray<Logic, LogicValue>>(
      LogicArray([lanes], 8, name: '${name}_lanes'),
      countWidth: widthFor(lanes + 1),
      name: name,
    );

void main() {
  tearDown(Simulator.reset);

  test('typed packer collects and zero-pads a scheduled terminal group',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final element = Logic(width: 8);
    final last = Logic();
    final write = Logic();
    final releaseAction = Logic();
    final clear = Logic();
    final core = ScheduledTypedFramePacker<Logic>(
      clk: clk,
      reset: reset,
      element: element,
      last: last,
      write: write,
      release: releaseAction,
      clear: clear,
      lanes: 4,
      countWidth: widthFor(4 + 1),
    );
    await core.build();
    unawaited(Simulator.run());

    reset.inject(1);
    element.inject(0);
    last.inject(0);
    write.inject(0);
    releaseAction.inject(0);
    clear.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    write.inject(1);
    for (final (value, terminal) in [(0x11, 0), (0x22, 0), (0x33, 1)]) {
      element.inject(value);
      last.inject(terminal);
      await clk.nextPosedge;
    }
    write.inject(0);
    last.inject(0);
    expect(core.outputOccupied.value, LogicValue.one);
    expect(core.packedFrame.validElements.value.toInt(), 3);
    expect(core.packedFrame.last.value, LogicValue.one);
    expect(core.packedFrame.data.packed.value.toInt(), 0x00332211);

    releaseAction.inject(1);
    await clk.nextPosedge;
    releaseAction.inject(0);
    expect(core.outputOccupied.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('frame unpacker emits only a scheduled counted prefix', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final load = Logic();
    final advance = Logic();
    final clear = Logic();
    final input = _typedFrame(4, 'input');
    final core = ScheduledFrameUnpacker<Logic>(
      clk: clk,
      reset: reset,
      loadFrame: input,
      load: load,
      advance: advance,
      clear: clear,
    );
    await core.build();
    unawaited(Simulator.run());

    reset.inject(1);
    input.inject(0);
    load.inject(0);
    advance.inject(0);
    clear.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    for (var lane = 0; lane < 4; lane++) {
      input.data.arrayElements[lane].inject(0x10 + lane);
    }
    input.validElements.inject(3);
    input.last.inject(1);
    load.inject(1);
    await clk.nextPosedge;
    load.inject(0);
    expect(core.active.value, LogicValue.one);
    expect(core.frame.data.value.toInt(), 0x10);
    expect(core.frame.last.value, LogicValue.zero);

    advance.inject(1);
    await clk.nextPosedge;
    expect(core.frame.data.value.toInt(), 0x11);
    expect(core.frame.last.value, LogicValue.zero);
    await clk.nextPosedge;
    expect(core.frame.data.value.toInt(), 0x12);
    expect(core.frame.last.value, LogicValue.one);
    await clk.nextPosedge;
    advance.inject(0);
    expect(core.active.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  for (final lanes in [1, 2, 4]) {
    test('frame width engines build nested at capacity $lanes', () async {
      final harness = _FrameWidthHarness(lanes);
      await harness.build();
      expect(harness.packer.index.width, widthFor(lanes));
      expect(harness.unpacker.index.width, widthFor(lanes));
      expect(harness.dumpSystemVerilog(), isNotEmpty);
    });
  }
}

class _FrameWidthHarness extends Module {
  late final ScheduledTypedFramePacker<Logic> packer;
  late final ScheduledFrameUnpacker<Logic> unpacker;

  _FrameWidthHarness(int lanes)
      : super(definitionName: 'FrameWidthHarness_N$lanes') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final element = addInput('element', Logic(width: 8), width: 8);
    final last = addInput('last', Logic());
    final write = addInput('write', Logic());
    final releaseAction = addInput('releaseAction', Logic());
    final load = addInput('load', Logic());
    final advance = addInput('advance', Logic());
    final clear = addInput('clear', Logic());
    final inputFrame = addTypedInput(
      'inputFrame',
      _typedFrame(lanes, 'input'),
    );
    final countWidth = widthFor(lanes + 1);

    packer = ScheduledTypedFramePacker<Logic>(
      clk: clk,
      reset: reset,
      element: element,
      last: last,
      write: write,
      release: releaseAction,
      clear: clear,
      lanes: lanes,
      countWidth: countWidth,
    );
    unpacker = ScheduledFrameUnpacker<Logic>(
      clk: clk,
      reset: reset,
      loadFrame: inputFrame,
      load: load,
      advance: advance,
      clear: clear,
    );

    addOutput('packedData', width: lanes * 8) <= packer.packedFrame.data.packed;
    addOutput('unpacked', width: 8) <= unpacker.frame.data;
  }
}
