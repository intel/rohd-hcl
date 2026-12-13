// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_to_ready_valid_adapter_test.dart
// Tests conversion from credited traffic to ready/valid traffic.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart' as vf;
import 'package:test/test.dart';

class _Payload extends LogicStructure {
  Logic get bits => elements[0];

  _Payload() : super([Logic(name: 'value', width: 8)], name: 'payload');

  _Payload._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _Payload clone({String? name}) => _Payload._clone(this, name: name);
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('buffers credit traffic and returns credits on accepted output',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = CreditInterface<_Payload>(_Payload());
    final downstream = ReadyValidInterface<_Payload>(_Payload());
    final adapter = CreditToReadyValidAdapter<_Payload>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        depth: 2);
    await adapter.build();
    expect(adapter.inputs['upstream_payload'], isA<_Payload>());
    expect(adapter.outputs['downstream_payload'], isA<_Payload>());

    final checker = vf.CreditChannelChecker('checker', null,
        clk: clk,
        reset: reset,
        debit: upstream.valid,
        creditReturn: upstream.creditReturn,
        configuration: vf.CreditChannelCheckConfiguration.uniform(
            poolCount: 1, initialCredits: 2, maximumCredits: 2),
        reportViolations: false);
    final monitor = vf.CreditChannelMonitor('monitor', null,
        clk: clk,
        reset: reset,
        debit: upstream.valid,
        creditReturn: upstream.creditReturn);
    final events = <vf.CreditTransferItem>[];
    monitor.stream.listen(events.add);
    unawaited(checker.run(vf.Phase()));
    unawaited(monitor.run(vf.Phase()));
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.bits.inject(0x11);
    await clk.nextPosedge;
    upstream.data.bits.inject(0x22);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(adapter.occupancy.value, LogicValue.ofInt(2, 2));
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.bits.value, LogicValue.ofInt(0x11, 8));
    expect(upstream.creditReturn.previousValue, LogicValue.zero);
    expect(checker.credits, [0]);

    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(upstream.creditReturn.previousValue, LogicValue.one);
    expect(downstream.data.bits.value, LogicValue.ofInt(0x22, 8));
    expect(checker.credits, [1]);
    downstream.ready.inject(0);

    upstream.valid.inject(1);
    upstream.data.bits.inject(0x33);
    await clk.nextPosedge;
    upstream.data.bits.inject(0x44);
    await clk.nextPosedge;
    expect(adapter.overflow.previousValue, LogicValue.one);
    expect(checker.violations.map((violation) => violation.id),
        contains('credit.no_credit'));
    expect(events.where((event) => event.kind == vf.CreditTransferKind.debit),
        hasLength(4));
    await Simulator.endSimulation();
  });
}
