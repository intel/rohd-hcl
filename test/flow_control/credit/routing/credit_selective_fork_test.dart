// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_selective_fork_test.dart
// Tests independently credited selective fan-out.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Payload extends LogicStructure {
  Logic get data => elements[0];
  Logic get tag => elements[1];

  _Payload()
      : super([
          Logic(name: 'data', width: 8),
          Logic(name: 'tag', width: 2),
        ], name: 'payload');

  _Payload._clone(LogicStructure original, {String? name})
      : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name ?? original.name,
        );

  @override
  _Payload clone({String? name}) => _Payload._clone(this, name: name);
}

CreditContract _contract(
  int initialCredits,
  int maximumCredits, {
  CreditSameCyclePolicy policy = CreditSameCyclePolicy.atomicNet,
}) =>
    CreditContract(
      initialCredits: initialCredits,
      maximumCredits: maximumCredits,
      sameCyclePolicy: policy,
    );

void main() {
  tearDown(Simulator.reset);

  for (final fanout in [1, 2, 4]) {
    test('fanout $fanout emits each selected destination once', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final upstream = CreditInterface<_Payload>(
        _Payload(),
        contract: _contract(
          1,
          1,
          policy: CreditSameCyclePolicy.debitThenReturn,
        ),
      );
      final downstreams = List.generate(
        fanout,
        (_) => CreditInterface<_Payload>(_Payload(), contract: _contract(0, 1)),
      );
      final selection = Logic(width: fanout);
      final fork = CreditSelectiveFork<_Payload>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstreams: downstreams,
        selection: selection,
      );
      await fork.build();
      unawaited(Simulator.run());

      reset.inject(1);
      upstream.valid.inject(0);
      upstream.data.data.inject(0);
      upstream.data.tag.inject(0);
      selection.inject(0);
      for (final downstream in downstreams) {
        downstream.creditReturn.inject(0);
      }
      await clk.nextPosedge;
      reset.inject(0);

      final selectedMask = (1 << fanout) - 1;
      selection.inject(selectedMask);
      upstream.valid.inject(1);
      upstream.data.data.inject(0x80 + fanout);
      upstream.data.tag.inject(fanout - 1);
      await clk.nextPosedge;
      upstream.valid.inject(0);
      expect(fork.occupied.value, LogicValue.one);
      expect(fork.remaining.value.toInt(), selectedMask);
      expect(upstream.creditReturn.value, LogicValue.zero);

      upstream.valid.inject(1);
      upstream.data.data.inject(0xee);
      await Simulator.tick();
      expect(fork.overflow.value, LogicValue.one);
      await clk.nextPosedge;
      upstream.valid.inject(0);
      expect(fork.remaining.value.toInt(), selectedMask);

      final deliveries = List<int>.filled(fanout, 0);
      for (var destination = 0; destination < fanout; destination++) {
        downstreams[destination].creditReturn.inject(1);
        await Simulator.tick();
        expect(fork.emitted.value.toInt(), 1 << destination);
        for (var index = 0; index < fanout; index++) {
          if (downstreams[index].valid.value == LogicValue.one) {
            deliveries[index]++;
            expect(
              downstreams[index].data.data.value,
              LogicValue.ofInt(0x80 + fanout, 8),
            );
          }
        }
        expect(
          upstream.creditReturn.value,
          destination == fanout - 1 ? LogicValue.one : LogicValue.zero,
        );
        await clk.nextPosedge;
        downstreams[destination].creditReturn.inject(0);
        await Simulator.tick();
      }
      expect(deliveries, everyElement(1));
      expect(fork.occupied.value, LogicValue.zero);
      expect(fork.remaining.value.toInt(), 0);

      selection.inject(0);
      upstream.valid.inject(1);
      upstream.data.data.inject(0x55);
      await Simulator.tick();
      expect(upstream.creditReturn.value, LogicValue.zero);
      expect(fork.emitted.value.toInt(), 0);
      await clk.nextPosedge;
      upstream.valid.inject(0);
      await Simulator.tick();
      expect(fork.occupied.value, LogicValue.zero);
      expect(upstream.creditReturn.value, LogicValue.one);
      await clk.nextPosedge;
      await Simulator.tick();
      expect(upstream.creditReturn.value, LogicValue.zero);

      selection.inject(1);
      upstream.valid.inject(1);
      await Simulator.tick();
      expect(fork.canLoad.value, LogicValue.one);
      expect(fork.overflow.value, LogicValue.zero);
      await clk.nextPosedge;
      upstream.valid.inject(0);
      expect(fork.occupied.value, LogicValue.one);
      reset.inject(1);
      await clk.nextPosedge;
      expect(fork.occupied.value, LogicValue.zero);
      expect(fork.remaining.value.toInt(), 0);

      await Simulator.endSimulation();
    });
  }

  test('outputs use independent initial balances and policies', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = CreditInterface<_Payload>(
      _Payload(),
      contract: _contract(1, 1, policy: CreditSameCyclePolicy.debitThenReturn),
    );
    final downstreams = [
      CreditInterface<_Payload>(_Payload(), contract: _contract(1, 1)),
      CreditInterface<_Payload>(
        _Payload(),
        contract: _contract(
          0,
          2,
          policy: CreditSameCyclePolicy.debitThenReturn,
        ),
      ),
    ];
    final selection = Logic(width: 2);
    final fork = CreditSelectiveFork<_Payload>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstreams: downstreams,
      selection: selection,
    );
    await fork.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    selection.inject(0);
    for (final downstream in downstreams) {
      downstream.creditReturn.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.data.inject(0x92);
    upstream.data.tag.inject(1);
    selection.inject(3);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    await Simulator.tick();
    expect(fork.emitted.value.toInt(), 1);
    expect(downstreams[0].valid.value, LogicValue.one);
    expect(downstreams[1].valid.value, LogicValue.zero);
    expect(upstream.creditReturn.value, LogicValue.zero);

    downstreams[1].creditReturn.inject(1);
    await Simulator.tick();
    expect(downstreams[1].valid.value, LogicValue.zero);
    await clk.nextPosedge;
    downstreams[1].creditReturn.inject(0);
    await Simulator.tick();
    expect(fork.emitted.value.toInt(), 2);
    expect(downstreams[1].valid.value, LogicValue.one);
    expect(upstream.creditReturn.value, LogicValue.one);
    await clk.nextPosedge;
    expect(fork.occupied.value, LogicValue.zero);

    await Simulator.endSimulation();
  });

  for (final fanout in [1, 2, 4]) {
    test('atomically replaces final completion for fanout $fanout', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final upstream = CreditInterface<_Payload>(
        _Payload(),
        contract: _contract(1, 1),
      );
      final downstreams = List.generate(
        fanout,
        (_) => CreditInterface<_Payload>(_Payload(), contract: _contract(0, 1)),
      );
      final selection = Logic(width: fanout);
      final fork = CreditSelectiveFork<_Payload>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstreams: downstreams,
        selection: selection,
      );
      await fork.build();
      unawaited(Simulator.run());

      reset.inject(1);
      upstream.valid.inject(0);
      selection.inject(0);
      for (final downstream in downstreams) {
        downstream.creditReturn.inject(0);
      }
      await clk.nextPosedge;
      reset.inject(0);

      final allSelected = (1 << fanout) - 1;
      final finalIndex = fanout - 1;
      final finalBit = 1 << finalIndex;
      upstream.valid.inject(1);
      upstream.data.data.inject(0xd1);
      upstream.data.tag.inject(1);
      selection.inject(allSelected);
      await clk.nextPosedge;
      upstream.valid.inject(0);

      final skewMask = allSelected & ~finalBit;
      if (skewMask != 0) {
        for (var index = 0; index < fanout; index++) {
          downstreams[index].creditReturn.inject((skewMask >> index) & 1);
        }
        await Simulator.tick();
        expect(fork.emitted.value.toInt(), skewMask);
        await clk.nextPosedge;
        for (final downstream in downstreams) {
          downstream.creditReturn.inject(0);
        }
        await Simulator.tick();
        expect(fork.remaining.value.toInt(), finalBit);
      }

      downstreams[finalIndex].creditReturn.inject(1);
      upstream.valid.inject(1);
      upstream.data.data.inject(0xd2);
      upstream.data.tag.inject(2);
      selection.inject(1);
      await Simulator.tick();
      expect(fork.canLoad.value, LogicValue.one);
      expect(fork.overflow.value, LogicValue.zero);
      expect(fork.emitted.value.toInt(), finalBit);
      expect(upstream.creditReturn.value, LogicValue.one);
      expect(
        downstreams[finalIndex].data.data.value,
        LogicValue.ofInt(0xd1, 8),
      );
      await clk.nextPosedge;

      downstreams[finalIndex].creditReturn.inject(0);
      upstream.valid.inject(0);
      await Simulator.tick();
      expect(fork.occupied.value, LogicValue.one);
      expect(fork.remaining.value.toInt(), 1);
      expect(downstreams[0].valid.value, LogicValue.zero);

      downstreams[0].creditReturn.inject(1);
      upstream.valid.inject(1);
      upstream.data.data.inject(0xd3);
      upstream.data.tag.inject(3);
      selection.inject(0);
      await Simulator.tick();
      expect(fork.canLoad.value, LogicValue.one);
      expect(fork.overflow.value, LogicValue.zero);
      expect(fork.emitted.value.toInt(), 1);
      expect(upstream.creditReturn.value, LogicValue.one);
      expect(downstreams[0].data.data.value, LogicValue.ofInt(0xd2, 8));
      await clk.nextPosedge;

      downstreams[0].creditReturn.inject(0);
      upstream.valid.inject(0);
      await Simulator.tick();
      expect(fork.occupied.value, LogicValue.zero);
      expect(fork.remaining.value.toInt(), 0);
      expect(fork.emitted.value.toInt(), 0);
      expect(upstream.creditReturn.value, LogicValue.one);
      expect(fork.downstreamCredits[0].value.toInt(), 0);
      await clk.nextPosedge;
      await Simulator.tick();
      expect(upstream.creditReturn.value, LogicValue.zero);

      await Simulator.endSimulation();
    });
  }

  test('delivers only a selected subset', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = CreditInterface<_Payload>(
      _Payload(),
      contract: _contract(1, 1, policy: CreditSameCyclePolicy.debitThenReturn),
    );
    final downstreams = List.generate(
      4,
      (_) => CreditInterface<_Payload>(_Payload(), contract: _contract(1, 1)),
    );
    final selection = Logic(width: 4);
    final fork = CreditSelectiveFork<_Payload>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstreams: downstreams,
      selection: selection,
    );
    await fork.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    selection.inject(0);
    for (final downstream in downstreams) {
      downstream.creditReturn.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.data.inject(0xa4);
    upstream.data.tag.inject(2);
    selection.inject(0x5);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    await Simulator.tick();
    expect(fork.emitted.value.toInt(), 0x5);
    expect(downstreams[0].valid.value, LogicValue.one);
    expect(downstreams[1].valid.value, LogicValue.zero);
    expect(downstreams[2].valid.value, LogicValue.one);
    expect(downstreams[3].valid.value, LogicValue.zero);
    expect(upstream.creditReturn.value, LogicValue.one);
    await clk.nextPosedge;
    expect(fork.occupied.value, LogicValue.zero);

    await Simulator.endSimulation();
  });

  test('common conservative override resolves unspecified outputs', () {
    final upstream = CreditInterface<Logic>(
      Logic(width: 8),
      contract: _contract(1, 1, policy: CreditSameCyclePolicy.debitThenReturn),
    );
    final downstreams = [
      CreditInterface<Logic>(Logic(width: 8)),
      CreditInterface<Logic>(Logic(width: 8)),
    ];
    final fork = CreditSelectiveFork<Logic>(
      clk: Logic(),
      reset: Logic(),
      upstream: upstream,
      downstreams: downstreams,
      selection: Logic(width: 2),
      initialDownstreamCredits: const [0, 1],
      maximumDownstreamCredits: const [1, 2],
      sameCyclePolicy: CreditSameCyclePolicy.debitThenReturn,
    );
    expect(
      fork.downstreamSameCyclePolicies,
      everyElement(CreditSameCyclePolicy.debitThenReturn),
    );
  });
}
