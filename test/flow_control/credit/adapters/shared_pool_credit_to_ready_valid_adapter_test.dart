// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// shared_pool_credit_to_ready_valid_adapter_test.dart
// Shared virtual-channel capacity integration test.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _SharedPoolFlit extends LogicStructure {
  Logic get data => elements[0];

  _SharedPoolFlit()
      : super([Logic(name: 'data', width: 8)], name: 'shared_pool_flit');

  _SharedPoolFlit._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _SharedPoolFlit clone({String? name}) =>
      _SharedPoolFlit._clone(this, name: name);
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('capacity released by one virtual channel is available to another',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = MultiPoolCreditInterface<_SharedPoolFlit>(
        _SharedPoolFlit(),
        poolCount: 2);
    final downstreams = List.generate(
        2, (_) => ReadyAndValidInterface<_SharedPoolFlit>(_SharedPoolFlit()));
    final adapter = SharedPoolCreditToReadyValidAdapter<_SharedPoolFlit>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstreams: downstreams,
        totalCapacity: 2);
    await adapter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    // VC0 can consume the complete shared budget.
    upstream.pool.inject(0);
    upstream.data.data.inject(0x10);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.data.data.inject(0x11);
    await clk.nextPosedge;
    expect(adapter.occupancy.value, LogicValue.ofInt(2, 2));

    // VC1 cannot enter until any pool frees shared capacity.
    upstream.pool.inject(1);
    upstream.data.data.inject(0x20);
    await clk.nextPosedge;
    expect(adapter.capacityExhausted.previousValue, LogicValue.one);
    expect(adapter.debit.previousValue, LogicValue.ofInt(0, 2));

    // Draining VC0 frees a global entry, which VC1 can then consume.
    upstream.valid.inject(0);
    downstreams[0].ready.inject(1);
    await clk.nextPosedge;
    downstreams[0].ready.inject(0);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(adapter.debit.previousValue, LogicValue.ofInt(2, 2));
    expect(downstreams[1].valid.value, LogicValue.one);
    expect(downstreams[1].data.data.value, LogicValue.ofInt(0x20, 8));
    await Simulator.endSimulation();
  });

  test('optionally refills shared capacity on a dequeue edge', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = MultiPoolCreditInterface<_SharedPoolFlit>(
        _SharedPoolFlit(),
        poolCount: 2);
    final downstreams = List.generate(
        2, (_) => ReadyAndValidInterface<_SharedPoolFlit>(_SharedPoolFlit()));
    final adapter = SharedPoolCreditToReadyValidAdapter<_SharedPoolFlit>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstreams: downstreams,
        totalCapacity: 1,
        allowSameCycleRefill: true);
    await adapter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);
    upstream.pool.inject(0);
    upstream.data.data.inject(0x10);
    upstream.valid.inject(1);
    await clk.nextPosedge;

    // Drain VC0 and admit VC1 on the same edge despite full pre-edge capacity.
    upstream.pool.inject(1);
    upstream.data.data.inject(0x20);
    downstreams[0].ready.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(adapter.debit.previousValue, LogicValue.ofInt(2, 2));
    expect(adapter.capacityExhausted.previousValue, LogicValue.zero);
    expect(downstreams[1].valid.value, LogicValue.one);
    expect(downstreams[1].data.data.value, LogicValue.ofInt(0x20, 8));
    await Simulator.endSimulation();
  });

  test('uses an injected quota policy to protect NoC virtual-channel capacity',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = MultiPoolCreditInterface<_SharedPoolFlit>(
        _SharedPoolFlit(),
        poolCount: 2);
    final downstreams = List.generate(
        2, (_) => ReadyAndValidInterface<_SharedPoolFlit>(_SharedPoolFlit()));
    final adapter = SharedPoolCreditToReadyValidAdapter<_SharedPoolFlit>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstreams: downstreams,
        totalCapacity: 2,
        admissionGenerator: perPoolQuotaAdmissionGenerator([1, 1]));
    await adapter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    // VC0 consumes its quota but cannot borrow VC1's reserved entry.
    upstream.pool.inject(0);
    upstream.data.data.inject(0x10);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.data.data.inject(0x11);
    await clk.nextPosedge;
    expect(adapter.policyBlocked.previousValue, LogicValue.one);
    expect(adapter.capacityExhausted.previousValue, LogicValue.zero);
    expect(adapter.debit.previousValue, LogicValue.ofInt(0, 2));

    // VC1 can still use its quota while aggregate capacity remains available.
    upstream.pool.inject(1);
    upstream.data.data.inject(0x20);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(adapter.debit.previousValue, LogicValue.ofInt(2, 2));

    // After VC0 drains, it may consume its quota again.
    downstreams[0].ready.inject(1);
    await clk.nextPosedge;
    downstreams[0].ready.inject(0);
    upstream.pool.inject(0);
    upstream.data.data.inject(0x12);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(adapter.debit.previousValue, LogicValue.ofInt(1, 2));
    await Simulator.endSimulation();
  });

  test('reclaims an inactive virtual-channel reservation', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = MultiPoolCreditInterface<_SharedPoolFlit>(
        _SharedPoolFlit(),
        poolCount: 2);
    final downstreams = List.generate(
        2, (_) => ReadyAndValidInterface<_SharedPoolFlit>(_SharedPoolFlit()));
    final adapter = SharedPoolCreditToReadyValidAdapter<_SharedPoolFlit>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstreams: downstreams,
        totalCapacity: 2,
        admissionGenerator:
            reclaimableQuotaAdmissionGenerator([1, 1], leaseTransfers: 1));
    await adapter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    // VC1 has never refreshed its reservation lease, so VC0 may borrow it.
    upstream.pool.inject(0);
    upstream.data.data.inject(0x10);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.data.data.inject(0x11);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(adapter.debit.previousValue, LogicValue.ofInt(1, 2));
    expect(adapter.policyBlocked.previousValue, LogicValue.zero);
    expect(adapter.occupancy.value, LogicValue.ofInt(2, 2));
    await Simulator.endSimulation();
  });

  test('retains a recently refreshed virtual-channel reservation', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = MultiPoolCreditInterface<_SharedPoolFlit>(
        _SharedPoolFlit(),
        poolCount: 2);
    final downstreams = List.generate(
        2, (_) => ReadyAndValidInterface<_SharedPoolFlit>(_SharedPoolFlit()));
    final adapter = SharedPoolCreditToReadyValidAdapter<_SharedPoolFlit>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstreams: downstreams,
        totalCapacity: 2,
        admissionGenerator:
            reclaimableQuotaAdmissionGenerator([1, 1], leaseTransfers: 2));
    await adapter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    // VC1 refreshes its lease, then drains while that reservation is retained.
    upstream.pool.inject(1);
    upstream.data.data.inject(0x20);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    downstreams[1].ready.inject(1);
    await clk.nextPosedge;
    downstreams[1].ready.inject(0);

    // VC0 uses its own quota, aging but not yet releasing VC1's lease.
    upstream.pool.inject(0);
    upstream.data.data.inject(0x10);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.data.data.inject(0x11);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(adapter.debit.previousValue, LogicValue.ofInt(0, 2));
    expect(adapter.policyBlocked.previousValue, LogicValue.one);
    expect(adapter.capacityExhausted.previousValue, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('preserves minimum shares while reclaiming surplus shared capacity',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = MultiPoolCreditInterface<_SharedPoolFlit>(
        _SharedPoolFlit(),
        poolCount: 2);
    final downstreams = List.generate(
        2, (_) => ReadyAndValidInterface<_SharedPoolFlit>(_SharedPoolFlit()));
    final adapter = SharedPoolCreditToReadyValidAdapter<_SharedPoolFlit>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstreams: downstreams,
        totalCapacity: 3,
        admissionGenerator:
            minimumShareAdmissionGenerator([1, 1], totalCapacity: 3));
    await adapter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    // VC0 takes its own share and borrows the one entry not reserved for VC1.
    upstream.pool.inject(0);
    upstream.data.data.inject(0x10);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.data.data.inject(0x11);
    await clk.nextPosedge;

    // The final entry remains reserved for VC1's minimum share.
    upstream.data.data.inject(0x12);
    await clk.nextPosedge;
    expect(adapter.policyBlocked.previousValue, LogicValue.one);
    expect(adapter.capacityExhausted.previousValue, LogicValue.zero);

    upstream.pool.inject(1);
    upstream.data.data.inject(0x20);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(adapter.debit.previousValue, LogicValue.ofInt(2, 2));
    expect(adapter.occupancy.value, LogicValue.ofInt(3, 2));
    await Simulator.endSimulation();
  });
}
