// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_pool_credit_to_ready_valid_adapter_test.dart
// Virtual-channel credit-pool integration test.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart' as vf;
import 'package:test/test.dart';

class _VirtualChannelFlit extends LogicStructure {
  Logic get virtualChannel => elements[0];
  Logic get data => elements[1];

  _VirtualChannelFlit()
      : super([Logic(name: 'virtual_channel'), Logic(name: 'data', width: 8)],
            name: 'virtual_channel_flit');

  _VirtualChannelFlit._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _VirtualChannelFlit clone({String? name}) =>
      _VirtualChannelFlit._clone(this, name: name);
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('independent virtual-channel pools do not block one another', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = MultiPoolCreditInterface<_VirtualChannelFlit>(
        _VirtualChannelFlit(),
        poolCount: 2);
    final downstreams = List.generate(
        2,
        (_) =>
            ReadyAndValidInterface<_VirtualChannelFlit>(_VirtualChannelFlit()));
    final adapter = MultiPoolCreditToReadyValidAdapter<_VirtualChannelFlit>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstreams: downstreams,
        depthPerPool: 1,
        poolDepths: [1, 2]);
    await adapter.build();
    final checker = vf.CreditChannelChecker('vcCredits', null,
        clk: clk,
        reset: reset,
        debit: adapter.debit,
        creditReturn: upstream.creditReturn,
        configuration: vf.CreditChannelCheckConfiguration(
            initialCredits: [1, 2], maximumCredits: [1, 2]),
        reportViolations: false);
    unawaited(checker.run(vf.Phase()));
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    // VC0 uses its sole entry and becomes full.
    upstream.pool.inject(0);
    upstream.data.virtualChannel.inject(0);
    upstream.data.data.inject(0x10);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    expect(adapter.debit.previousValue, LogicValue.ofInt(1, 2));
    expect(downstreams[0].valid.value, LogicValue.one);
    expect(downstreams[0].data.data.value, LogicValue.ofInt(0x10, 8));

    // A second VC0 flit is rejected, but that must not affect VC1.
    upstream.data.data.inject(0x11);
    await clk.nextPosedge;
    expect(adapter.overflow.previousValue, LogicValue.ofInt(1, 2));
    expect(adapter.debit.previousValue, LogicValue.ofInt(0, 2));

    upstream.pool.inject(1);
    upstream.data.virtualChannel.inject(1);
    upstream.data.data.inject(0x20);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(adapter.debit.previousValue, LogicValue.ofInt(2, 2));
    expect(downstreams[1].valid.value, LogicValue.one);
    expect(downstreams[1].data.data.value, LogicValue.ofInt(0x20, 8));

    // VC1 has a deeper independent pool and accepts a second flit.
    upstream.data.data.inject(0x21);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(adapter.debit.previousValue, LogicValue.ofInt(2, 2));
    expect(adapter.overflow.previousValue, LogicValue.ofInt(0, 2));

    // Draining only VC0 returns only VC0's credit.
    downstreams[0].ready.inject(1);
    await clk.nextPosedge;
    expect(upstream.creditReturn.previousValue, LogicValue.ofInt(1, 2));
    expect(checker.credits, [1, 0]);
    expect(checker.violations, isEmpty);
    await Simulator.endSimulation();
  });

  test('supports scalar payloads and a non-power-of-two pool count', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = MultiPoolCreditInterface<Logic>(
        Logic(width: 8, name: 'flit'),
        poolCount: 3);
    final downstreams =
        List.generate(3, (_) => ReadyAndValidInterface<Logic>(Logic(width: 8)));
    final adapter = MultiPoolCreditToReadyValidAdapter<Logic>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstreams: downstreams,
        depthPerPool: 1);
    await adapter.build();
    expect(upstream.pool.width, 2);
    expect(adapter.inputs['upstream_pool']!.width, 2);
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    upstream.pool.inject(2);
    upstream.data.inject(0x5a);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(adapter.debit.previousValue, LogicValue.ofInt(4, 3));
    expect(downstreams[2].valid.value, LogicValue.one);
    expect(downstreams[2].data.value, LogicValue.ofInt(0x5a, 8));

    downstreams[2].ready.inject(1);
    await clk.nextPosedge;
    downstreams[2].ready.inject(0);
    expect(upstream.creditReturn.previousValue, LogicValue.ofInt(4, 3));

    upstream.pool.inject(3);
    upstream.data.inject(0x7e);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(adapter.invalidPool.previousValue, LogicValue.one);
    expect(adapter.debit.previousValue, LogicValue.ofInt(0, 3));
    await Simulator.endSimulation();
  });
}
