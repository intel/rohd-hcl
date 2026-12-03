// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_fifo_test.dart
// Tests buffered credit-to-credit FIFO action mapping.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Payload extends LogicStructure {
  Logic get bits => elements.single;

  _Payload() : super([Logic(name: 'value', width: 8)], name: 'payload');

  _Payload._clone(LogicStructure original, {String? name})
      : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name ?? original.name,
        );

  @override
  _Payload clone({String? name}) => _Payload._clone(this, name: name);
}

void main() {
  tearDown(Simulator.reset);

  for (final depth in [1, 2, 4]) {
    test(
      'depth $depth reuses a returned credit for full replacement',
      () async {
        final clk = SimpleClockGenerator(10).clk;
        final reset = Logic();
        final upstream = CreditInterface<_Payload>(_Payload());
        final downstream = CreditInterface<_Payload>(_Payload());
        final fifo = CreditFifo<_Payload>(
          clk: clk,
          reset: reset,
          upstream: upstream,
          downstream: downstream,
          depth: depth,
          initialDownstreamCredits: 0,
        );
        await fifo.build();
        expect(fifo.inputs['upstream_payload'], isA<_Payload>());
        expect(fifo.outputs['downstream_payload'], isA<_Payload>());
        unawaited(Simulator.run());

        reset.inject(1);
        upstream.valid.inject(0);
        downstream.creditReturn.inject(0);
        await clk.nextPosedge;
        reset.inject(0);
        expect(fifo.empty.value, LogicValue.one);
        expect(fifo.full.value, LogicValue.zero);
        expect(fifo.downstreamCredits.value.toInt(), 0);

        for (var index = 0; index < depth; index++) {
          upstream.valid.inject(1);
          upstream.data.bits.inject(0x10 + index);
          await clk.nextPosedge;
          expect(downstream.valid.previousValue, LogicValue.zero);
        }
        expect(fifo.full.value, LogicValue.one);
        expect(
          fifo.occupancy.value,
          LogicValue.ofInt(depth, (depth + 1).log2Ceil),
        );
        expect(downstream.valid.value, LogicValue.zero);
        expect(downstream.data.bits.value, LogicValue.ofInt(0x10, 8));

        upstream.data.bits.inject(0xee);
        await clk.nextPosedge;
        expect(fifo.overflow.previousValue, LogicValue.one);
        expect(fifo.occupancy.value.toInt(), depth);

        upstream.data.bits.inject(0x70 + depth);
        downstream.creditReturn.inject(1);
        await Simulator.tick();
        expect(downstream.valid.value, LogicValue.one);
        expect(downstream.data.bits.value, LogicValue.ofInt(0x10, 8));
        expect(upstream.creditReturn.value, LogicValue.one);
        expect(fifo.overflow.value, LogicValue.zero);
        expect(fifo.full.value, LogicValue.one);
        expect(fifo.occupancy.value.toInt(), depth);
        expect(fifo.downstreamCredits.value.toInt(), 0);

        await clk.nextPosedge;
        upstream.valid.inject(0);
        downstream.creditReturn.inject(0);
        await Simulator.tick();
        expect(upstream.creditReturn.value, LogicValue.zero);
        expect(fifo.full.value, LogicValue.one);
        expect(fifo.occupancy.value.toInt(), depth);
        expect(fifo.downstreamCredits.value.toInt(), 0);
        expect(
          downstream.valid.value,
          LogicValue.zero,
          reason: 'The replacement must not emit without another credit.',
        );

        upstream.valid.inject(0);
        final remaining = [
          for (var index = 1; index < depth; index++) 0x10 + index,
          0x70 + depth,
        ];
        for (var index = 0; index < remaining.length; index++) {
          final expected = remaining[index];
          downstream.creditReturn.inject(1);
          await Simulator.tick();
          expect(downstream.valid.value, LogicValue.one);
          expect(downstream.data.bits.value, LogicValue.ofInt(expected, 8));
          expect(upstream.creditReturn.value, LogicValue.one);
          expect(fifo.downstreamCredits.value.toInt(), 0);
          await clk.nextPosedge;
          downstream.creditReturn.inject(0);
          await Simulator.tick();
          expect(upstream.creditReturn.value, LogicValue.zero);
          expect(downstream.valid.value, LogicValue.zero);
          expect(fifo.occupancy.value.toInt(), remaining.length - index - 1);
        }
        expect(fifo.empty.value, LogicValue.one);
        expect(fifo.occupancy.value.toInt(), 0);

        await Simulator.endSimulation();
      },
    );
  }

  test('zero-balance return funds an emission without replacement', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = CreditInterface<_Payload>(_Payload());
    final downstream = CreditInterface<_Payload>(_Payload());
    final fifo = CreditFifo<_Payload>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      depth: 2,
      initialDownstreamCredits: 0,
    );
    await fifo.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.creditReturn.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.bits.inject(0x35);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(fifo.occupancy.value.toInt(), 1);
    expect(downstream.valid.value, LogicValue.zero);

    downstream.creditReturn.inject(1);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.bits.value, LogicValue.ofInt(0x35, 8));
    expect(upstream.creditReturn.value, LogicValue.one);
    expect(fifo.downstreamCredits.value.toInt(), 0);

    await clk.nextPosedge;
    downstream.creditReturn.inject(0);
    await Simulator.tick();
    expect(fifo.empty.value, LogicValue.one);
    expect(fifo.occupancy.value.toInt(), 0);
    expect(fifo.downstreamCredits.value.toInt(), 0);
    expect(upstream.creditReturn.value, LogicValue.zero);

    await Simulator.endSimulation();
  });

  test('maximum-balance return and emission form a legal atomic update',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = CreditInterface<_Payload>(_Payload());
    final downstream = CreditInterface<_Payload>(_Payload());
    final fifo = CreditFifo<_Payload>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      depth: 1,
      initialDownstreamCredits: 2,
      maximumDownstreamCredits: 2,
    );
    await fifo.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.creditReturn.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.bits.inject(0x46);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    downstream.creditReturn.inject(1);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.bits.value, LogicValue.ofInt(0x46, 8));
    expect(fifo.downstreamCreditOverflow.value, LogicValue.zero);
    expect(fifo.downstreamCredits.value.toInt(), 2);

    await clk.nextPosedge;
    downstream.creditReturn.inject(0);
    await Simulator.tick();
    expect(fifo.empty.value, LogicValue.one);
    expect(fifo.downstreamCredits.value.toInt(), 2);
    expect(fifo.downstreamCreditOverflow.value, LogicValue.zero);

    await Simulator.endSimulation();
  });

  test('overflowing return without a stored debit is rejected', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = CreditInterface<_Payload>(_Payload());
    final downstream = CreditInterface<_Payload>(_Payload());
    final fifo = CreditFifo<_Payload>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      depth: 1,
      initialDownstreamCredits: 1,
      maximumDownstreamCredits: 1,
    );
    await fifo.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.creditReturn.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    downstream.creditReturn.inject(1);
    await Simulator.tick();
    expect(fifo.empty.value, LogicValue.one);
    expect(downstream.valid.value, LogicValue.zero);
    expect(upstream.creditReturn.value, LogicValue.zero);
    expect(fifo.downstreamCreditOverflow.value, LogicValue.one);

    await clk.nextPosedge;
    downstream.creditReturn.inject(0);
    await Simulator.tick();
    expect(fifo.downstreamCredits.value.toInt(), 1);
    expect(downstream.valid.value, LogicValue.zero);

    await Simulator.endSimulation();
  });

  test('debit-then-return keeps next-cycle availability', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = CreditInterface<_Payload>(_Payload());
    final downstream = CreditInterface<_Payload>(_Payload());
    final fifo = CreditFifo<_Payload>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      depth: 1,
      initialDownstreamCredits: 0,
      sameCyclePolicy: CreditSameCyclePolicy.debitThenReturn,
    );
    await fifo.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.creditReturn.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.bits.inject(0x57);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    downstream.creditReturn.inject(1);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.zero);
    expect(upstream.creditReturn.value, LogicValue.zero);
    expect(fifo.downstreamCredits.value.toInt(), 0);

    await clk.nextPosedge;
    downstream.creditReturn.inject(0);
    await Simulator.tick();
    expect(fifo.downstreamCredits.value.toInt(), 1);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.bits.value, LogicValue.ofInt(0x57, 8));

    await clk.nextPosedge;
    await Simulator.tick();
    expect(fifo.empty.value, LogicValue.one);
    expect(fifo.downstreamCredits.value.toInt(), 0);

    await Simulator.endSimulation();
  });

  test('same-cycle policy participates in the definition name', () {
    CreditFifo<Logic> makeFifo(CreditSameCyclePolicy sameCyclePolicy) =>
        CreditFifo<Logic>(
          clk: Logic(),
          reset: Logic(),
          upstream: CreditInterface<Logic>(Logic(width: 8)),
          downstream: CreditInterface<Logic>(Logic(width: 8)),
          depth: 2,
          initialDownstreamCredits: 0,
          sameCyclePolicy: sameCyclePolicy,
        );

    final atomic = makeFifo(CreditSameCyclePolicy.atomicNet);
    final conservative = makeFifo(CreditSameCyclePolicy.debitThenReturn);

    expect(atomic.definitionName, contains('_PA_'));
    expect(conservative.definitionName, contains('_PD_'));
    expect(atomic.definitionName, isNot(conservative.definitionName));
  });

  test('reset provisions the configured downstream credit balance', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = CreditInterface<_Payload>(_Payload());
    final downstream = CreditInterface<_Payload>(_Payload());
    final fifo = CreditFifo<_Payload>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      depth: 2,
      initialDownstreamCredits: 2,
      maximumDownstreamCredits: 3,
    );
    await fifo.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.creditReturn.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    expect(fifo.downstreamCredits.value.toInt(), 2);

    downstream.creditReturn.inject(1);
    await clk.nextPosedge;
    expect(fifo.downstreamCredits.value.toInt(), 3);
    downstream.creditReturn.inject(1);
    await clk.nextPosedge;
    expect(fifo.downstreamCreditOverflow.previousValue, LogicValue.one);
    expect(fifo.downstreamCredits.value.toInt(), 3);

    await Simulator.endSimulation();
  });

  test('rejects impossible downstream credit configuration', () {
    expect(
      () => CreditFifo<Logic>(
        clk: Logic(),
        reset: Logic(),
        upstream: CreditInterface<Logic>(Logic(width: 8)),
        downstream: CreditInterface<Logic>(Logic(width: 8)),
        depth: 2,
        initialDownstreamCredits: 3,
        maximumDownstreamCredits: 2,
      ),
      throwsArgumentError,
    );
  });
}
