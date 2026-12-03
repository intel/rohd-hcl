// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// round_robin_shared_pool_adapter_test.dart
// Tests fair multi-ingress shared-pool admission.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

List<Logic> _sourceOneFirst(
        {required List<Logic> requests,
        required Logic accepted,
        required Logic clk,
        required Logic reset,
        required String name}) =>
    [requests[0] & ~requests[1], requests[1]];

void main() {
  tearDown(Simulator.reset);

  test('alternates admitted sources and returns credit to the stored source',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final sources = List.generate(
        2,
        (_) => ReadyAndValidInterface<PoolRequest<Logic>>(
            PoolRequest(Logic(width: 8, name: 'data'), poolCount: 1)));
    final downstream =
        ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final adapter = RoundRobinSharedPoolAdapter<Logic>(
        clk: clk,
        reset: reset,
        sources: sources,
        downstreams: [downstream],
        totalCapacity: 2);
    await adapter.build();
    unawaited(Simulator.run());
    reset.inject(1);
    downstream.ready.inject(0);
    for (var source = 0; source < 2; source++) {
      sources[source].valid.inject(0);
      sources[source].data.pool.inject(0);
      sources[source].data.data.inject(0x10 + source);
    }
    await clk.nextPosedge;
    reset.inject(0);
    for (final source in sources) {
      source.valid.inject(1);
    }
    await clk.nextPosedge;
    expect(adapter.grant.previousValue, LogicValue.ofInt(1, 2));
    await clk.nextPosedge;
    expect(adapter.grant.previousValue, LogicValue.ofInt(2, 2));
    sources[0].valid.inject(0);
    sources[1].valid.inject(0);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(adapter.creditReturn.previousValue, LogicValue.ofInt(1, 2));
    await clk.nextPosedge;
    expect(adapter.creditReturn.previousValue, LogicValue.ofInt(2, 2));
    await Simulator.endSimulation();
  });

  test('uses an injected source-priority generator', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final sources = List.generate(
        2,
        (_) => ReadyAndValidInterface<PoolRequest<Logic>>(
            PoolRequest(Logic(width: 8, name: 'data'), poolCount: 1)));
    final downstream =
        ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final adapter = RoundRobinSharedPoolAdapter<Logic>(
        clk: clk,
        reset: reset,
        sources: sources,
        downstreams: [downstream],
        totalCapacity: 1,
        grantGenerator: _sourceOneFirst,
        grantGeneratorName: 'sourceOneFirst');
    await adapter.build();
    unawaited(Simulator.run());
    reset.inject(1);
    downstream.ready.inject(0);
    for (final source in sources) {
      source.valid.inject(0);
      source.data.pool.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);
    sources[0].valid.inject(1);
    sources[1].valid.inject(1);
    await clk.nextPosedge;
    expect(adapter.grant.previousValue, LogicValue.ofInt(2, 2));
    expect(sources[0].ready.previousValue, LogicValue.zero);
    expect(sources[1].ready.previousValue, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('bounds persistent-source starvation under shared ingress contention',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final sources = List.generate(
        3,
        (_) => ReadyAndValidInterface<PoolRequest<Logic>>(
            PoolRequest(Logic(width: 8, name: 'data'), poolCount: 1)));
    final downstream =
        ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final adapter = RoundRobinSharedPoolAdapter<Logic>(
        clk: clk,
        reset: reset,
        sources: sources,
        downstreams: [downstream],
        totalCapacity: 3);
    await adapter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    downstream.ready.inject(0);
    for (var source = 0; source < sources.length; source++) {
      sources[source].valid.inject(0);
      sources[source].data.pool.inject(0);
      sources[source].data.data.inject(0x10 + source);
    }
    await clk.nextPosedge;
    reset.inject(0);
    for (final source in sources) {
      source.valid.inject(1);
    }

    final grants = <int>[];
    for (var transfer = 0; transfer < sources.length; transfer++) {
      await clk.nextPosedge;
      grants.add(adapter.grant.previousValue!.toInt());
    }
    expect(grants, [1, 2, 4]);
    expect(adapter.roundRobinStarvationBound, 2);
    expect(roundRobinSharedPoolStarvationBound(3), 2);
    await Simulator.endSimulation();
  });
}
