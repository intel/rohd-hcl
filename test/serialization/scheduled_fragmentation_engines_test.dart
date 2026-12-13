// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// scheduled_fragmentation_engines_test.dart
// Tests protocol-neutral scheduled fragmentation and reassembly.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('fragmenter loads, advances, and validates a four-fragment count',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final transaction = Logic(width: 8);
    final fragmentCount = Logic(width: widthFor(4 + 1));
    final load = Logic();
    final advance = Logic();
    final clear = Logic();
    final core = ScheduledFragmenterEngine<Logic, Logic>(
      clk: clk,
      reset: reset,
      transaction: transaction,
      fragmentCount: fragmentCount,
      load: load,
      advance: advance,
      clear: clear,
      maximumFragments: 4,
      generatorName: 'addIndex',
      fragmentGenerator: (value, index) =>
          (value + index.zeroExtend(value.width)).getRange(0, value.width),
    );
    await core.build();
    unawaited(Simulator.run());

    reset.inject(1);
    transaction.inject(0);
    fragmentCount.inject(0);
    load.inject(0);
    advance.inject(0);
    clear.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    transaction.inject(0x40);
    fragmentCount.inject(4);
    load.inject(1);
    await clk.nextPosedge;
    load.inject(0);
    expect(core.active.value, LogicValue.one);
    expect(core.data.value.toInt(), 0x40);
    expect(core.last.value, LogicValue.zero);

    advance.inject(1);
    for (var index = 1; index < 4; index++) {
      await clk.nextPosedge;
      expect(core.fragmentIndex.value.toInt(), index);
      expect(core.data.value.toInt(), 0x40 + index);
      expect(core.last.value.toBool(), index == 3);
    }
    await clk.nextPosedge;
    advance.inject(0);
    expect(core.active.value, LogicValue.zero);

    fragmentCount.inject(0);
    load.inject(1);
    await clk.nextNegedge;
    expect(core.invalidFragmentCount.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('reassembler writes, retains, and releases a completed transaction',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final fragment = Logic(width: 8);
    final last = Logic();
    final write = Logic();
    final releaseAction = Logic();
    final clear = Logic();
    final core = ScheduledReassemblerEngine<Logic, Logic>(
      clk: clk,
      reset: reset,
      fragment: fragment,
      last: last,
      write: write,
      release: releaseAction,
      clear: clear,
      maximumFragments: 4,
      generatorName: 'combineFragments',
      reassemblyGenerator: (fragments, count) =>
          fragments[0].zeroExtend(16) | (fragments[1].zeroExtend(16) << 8),
    );
    await core.build();
    unawaited(Simulator.run());

    reset.inject(1);
    fragment.inject(0);
    last.inject(0);
    write.inject(0);
    releaseAction.inject(0);
    clear.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    fragment.inject(0x34);
    write.inject(1);
    await clk.nextPosedge;
    fragment.inject(0x12);
    last.inject(1);
    await clk.nextPosedge;
    write.inject(0);
    last.inject(0);
    expect(core.outputAvailable.value, LogicValue.one);
    expect(core.fragmentCount.value.toInt(), 2);
    expect(core.data.value.toInt(), 0x1234);

    fragment.inject(0xff);
    await clk.nextPosedge;
    expect(core.data.value.toInt(), 0x1234);
    releaseAction.inject(1);
    await clk.nextPosedge;
    releaseAction.inject(0);
    expect(core.outputAvailable.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  for (final maximumFragments in [1, 2, 4]) {
    test('fragmentation engines build nested at capacity $maximumFragments',
        () async {
      final harness = _FragmentationHarness(maximumFragments);
      await harness.build();
      expect(
        harness.fragmenter.fragmentIndex.width,
        widthFor(maximumFragments),
      );
      expect(
        harness.reassembler.fragmentCount.width,
        widthFor(maximumFragments + 1),
      );
      expect(harness.dumpSystemVerilog(), isNotEmpty);
    });
  }
}

class _FragmentationHarness extends Module {
  late final ScheduledFragmenterEngine<Logic, Logic> fragmenter;
  late final ScheduledReassemblerEngine<Logic, Logic> reassembler;

  _FragmentationHarness(int maximumFragments)
      : super(
          definitionName: 'FragmentationHarness_M$maximumFragments',
        ) {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final transaction = addInput('transaction', Logic(width: 8), width: 8);
    final fragmentCount = addInput(
      'fragmentCount',
      Logic(width: widthFor(maximumFragments + 1)),
      width: widthFor(maximumFragments + 1),
    );
    final load = addInput('load', Logic());
    final advance = addInput('advance', Logic());
    final fragment = addInput('fragment', Logic(width: 8), width: 8);
    final last = addInput('last', Logic());
    final write = addInput('write', Logic());
    final releaseAction = addInput('releaseAction', Logic());
    final clear = addInput('clear', Logic());

    fragmenter = ScheduledFragmenterEngine<Logic, Logic>(
      clk: clk,
      reset: reset,
      transaction: transaction,
      fragmentCount: fragmentCount,
      load: load,
      advance: advance,
      clear: clear,
      maximumFragments: maximumFragments,
      generatorName: 'addIndex',
      fragmentGenerator: (value, index) =>
          (value + index.zeroExtend(value.width)).getRange(0, value.width),
    );
    reassembler = ScheduledReassemblerEngine<Logic, Logic>(
      clk: clk,
      reset: reset,
      fragment: fragment,
      last: last,
      write: write,
      release: releaseAction,
      clear: clear,
      maximumFragments: maximumFragments,
      generatorName: 'firstFragment',
      reassemblyGenerator: (fragments, count) => fragments.first,
    );

    addOutput('generatedFragment', width: 8) <= fragmenter.data;
    addOutput('reassembled', width: 8) <= reassembler.data;
  }
}
