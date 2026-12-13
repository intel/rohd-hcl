// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_policy_mux_test.dart
// Tests buffered credited N-to-1 policy routing.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Payload extends LogicStructure {
  Logic get data => elements[0];
  Logic get source => elements[1];

  _Payload()
      : super([
          Logic(name: 'data', width: 8),
          Logic(name: 'source', width: 2),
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

  for (final count in [1, 2, 4]) {
    final depth = count;
    test('round robin buffers $count sources at depth $depth', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final upstreams = List.generate(
        count,
        (_) => CreditInterface<_Payload>(
          _Payload(),
          contract: _contract(depth, depth),
        ),
      );
      final downstream = CreditInterface<_Payload>(
        _Payload(),
        contract: _contract(0, 1),
      );
      final mux = CreditRoundRobinMux<_Payload>(
        clk: clk,
        reset: reset,
        upstreams: upstreams,
        downstream: downstream,
        inputDepth: depth,
      );
      await mux.build();
      unawaited(Simulator.run());

      reset.inject(1);
      downstream.creditReturn.inject(0);
      for (final upstream in upstreams) {
        upstream.valid.inject(0);
        upstream.data.data.inject(0);
        upstream.data.source.inject(0);
      }
      await clk.nextPosedge;
      reset.inject(0);

      for (var index = 0; index < count; index++) {
        upstreams[index].valid.inject(1);
        upstreams[index].data.data.inject(0x10 + index);
        upstreams[index].data.source.inject(index);
      }
      await clk.nextPosedge;
      for (var index = 1; index < depth; index++) {
        for (var source = 0; source < count; source++) {
          upstreams[source].valid.inject(source == 0 ? 1 : 0);
        }
        upstreams[0].data.data.inject(0x40 + index);
        await clk.nextPosedge;
      }
      expect(mux.occupancies[0].value.toInt(), depth);

      for (var source = 0; source < count; source++) {
        upstreams[source].valid.inject(source == 0 ? 1 : 0);
      }
      upstreams[0].data.data.inject(0xee);
      await Simulator.tick();
      expect(mux.overflow[0].value, LogicValue.one);
      await clk.nextPosedge;
      expect(mux.occupancies[0].value.toInt(), depth);
      for (final upstream in upstreams) {
        upstream.valid.inject(0);
      }

      for (var cycle = 0; cycle < 2; cycle++) {
        await clk.nextPosedge;
        expect(downstream.valid.previousValue, LogicValue.zero);
        expect(mux.grant.previousValue!.toInt(), 1);
        expect(mux.completedGrant.previousValue!.toInt(), 0);
      }

      for (var expected = 0; expected < count; expected++) {
        downstream.creditReturn.inject(1);
        await Simulator.tick();
        expect(downstream.valid.value, LogicValue.one);
        expect(mux.grant.value.toInt(), 1 << expected);
        expect(
          downstream.data.data.value,
          LogicValue.ofInt(0x10 + expected, 8),
        );
        for (var source = 0; source < count; source++) {
          expect(
            upstreams[source].creditReturn.value,
            source == expected ? LogicValue.one : LogicValue.zero,
          );
        }
        expect(mux.downstreamCredits.value.toInt(), 0);
        await clk.nextPosedge;
        downstream.creditReturn.inject(0);
        await Simulator.tick();
      }

      for (var index = 1; index < depth; index++) {
        downstream.creditReturn.inject(1);
        await Simulator.tick();
        expect(downstream.valid.value, LogicValue.one);
        expect(mux.grant.value.toInt(), 1);
        expect(downstream.data.data.value, LogicValue.ofInt(0x40 + index, 8));
        expect(upstreams[0].creditReturn.value, LogicValue.one);
        await clk.nextPosedge;
        downstream.creditReturn.inject(0);
        await Simulator.tick();
      }
      for (final occupancy in mux.occupancies) {
        expect(occupancy.value.toInt(), 0);
      }
      expect(mux.empty.value.toInt(), (1 << count) - 1);

      await Simulator.endSimulation();
    });
  }

  test('debit-then-return delays output eligibility by one edge', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = CreditInterface<_Payload>(
      _Payload(),
      contract: _contract(1, 1),
    );
    final downstream = CreditInterface<_Payload>(
      _Payload(),
      contract: _contract(0, 1, policy: CreditSameCyclePolicy.debitThenReturn),
    );
    final mux = CreditRoundRobinMux<_Payload>(
      clk: clk,
      reset: reset,
      upstreams: [upstream],
      downstream: downstream,
    );
    await mux.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.creditReturn.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.data.inject(0x61);
    upstream.data.source.inject(0);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    downstream.creditReturn.inject(1);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.zero);

    await clk.nextPosedge;
    downstream.creditReturn.inject(0);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.data.value, LogicValue.ofInt(0x61, 8));
    expect(upstream.creditReturn.value, LogicValue.one);
    await clk.nextPosedge;
    expect(mux.empty.value, LogicValue.one);

    await Simulator.endSimulation();
  });

  test('source return funds full FIFO replacement on the same edge', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = CreditInterface<_Payload>(
      _Payload(),
      contract: _contract(1, 1),
    );
    final downstream = CreditInterface<_Payload>(
      _Payload(),
      contract: _contract(0, 1),
    );
    final mux = CreditRoundRobinMux<_Payload>(
      clk: clk,
      reset: reset,
      upstreams: [upstream],
      downstream: downstream,
    );
    await mux.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.creditReturn.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.data.inject(0x11);
    upstream.data.source.inject(0);
    await clk.nextPosedge;
    expect(mux.full.value, LogicValue.one);

    upstream.data.data.inject(0x22);
    downstream.creditReturn.inject(1);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.data.value, LogicValue.ofInt(0x11, 8));
    expect(upstream.creditReturn.value, LogicValue.one);
    expect(mux.overflow.value, LogicValue.zero);
    await clk.nextPosedge;

    upstream.valid.inject(0);
    downstream.creditReturn.inject(0);
    await Simulator.tick();
    expect(mux.full.value, LogicValue.one);
    expect(mux.occupancies.single.value.toInt(), 1);
    expect(downstream.data.data.value, LogicValue.ofInt(0x22, 8));
    expect(downstream.valid.value, LogicValue.zero);

    await Simulator.endSimulation();
  });

  test(
    'policy shell composes fixed priority through the neutral core',
    () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final upstreams = List.generate(
        2,
        (_) => CreditInterface<_Payload>(_Payload(), contract: _contract(1, 1)),
      );
      final downstream = CreditInterface<_Payload>(
        _Payload(),
        contract: _contract(1, 1),
      );
      final mux = CreditPolicyMux<_Payload>(
        clk: clk,
        reset: reset,
        upstreams: upstreams,
        downstream: downstream,
        policy: fixedPriorityArbitrationPolicy,
      );
      await mux.build();
      unawaited(Simulator.run());

      reset.inject(1);
      downstream.creditReturn.inject(0);
      for (var index = 0; index < upstreams.length; index++) {
        upstreams[index].valid.inject(0);
        upstreams[index].data.data.inject(0x70 + index);
        upstreams[index].data.source.inject(index);
      }
      await clk.nextPosedge;
      reset.inject(0);
      for (final upstream in upstreams) {
        upstream.valid.inject(1);
      }
      await clk.nextPosedge;
      for (final upstream in upstreams) {
        upstream.valid.inject(0);
      }
      await Simulator.tick();
      expect(downstream.valid.value, LogicValue.one);
      expect(mux.grant.value.toInt(), 1);
      expect(downstream.data.data.value, LogicValue.ofInt(0x70, 8));

      await Simulator.endSimulation();
    },
  );

  test('supports independently provisioned input depths', () async {
    final upstreams = [
      CreditInterface<Logic>(
        Logic(width: 8),
        contract: _contract(1, 1),
      ),
      CreditInterface<Logic>(
        Logic(width: 8),
        contract: _contract(4, 4),
      ),
    ];
    final downstream = CreditInterface<Logic>(
      Logic(width: 8),
      contract: _contract(1, 2),
    );
    final mux = CreditRoundRobinMux<Logic>(
      clk: Logic(),
      reset: Logic(),
      upstreams: upstreams,
      downstream: downstream,
      inputDepths: const [1, 4],
    );
    expect(mux.inputDepths, [1, 4]);
    await mux.build();
    expect(mux.occupancies[0].width, 1);
    expect(mux.occupancies[1].width, 3);
  });

  test('rejects input contracts that disagree with FIFO capacity', () {
    final upstream = CreditInterface<Logic>(
      Logic(width: 8),
      contract: _contract(1, 1),
    );
    final downstream = CreditInterface<Logic>(
      Logic(width: 8),
      contract: _contract(1, 1),
    );
    expect(
      () => CreditRoundRobinMux<Logic>(
        clk: Logic(),
        reset: Logic(),
        upstreams: [upstream],
        downstream: downstream,
        inputDepth: 2,
      ),
      throwsArgumentError,
    );
  });

  test('rejects grant-only advancement without an emission', () {
    final upstream = CreditInterface<Logic>(
      Logic(width: 8),
      contract: _contract(1, 1),
    );
    final downstream = CreditInterface<Logic>(
      Logic(width: 8),
      contract: _contract(1, 1),
    );
    expect(
      () => CreditPolicyMux<Logic>(
        clk: Logic(),
        reset: Logic(),
        upstreams: [upstream],
        downstream: downstream,
        policy: fixedPriorityArbitrationPolicy,
        advanceMode: ArbitrationAdvanceMode.onGrant,
      ),
      throwsArgumentError,
    );
  });
}
