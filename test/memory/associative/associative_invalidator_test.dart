// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// associative_invalidator_test.dart
// Tests the protocol-neutral associative invalidation sequencer.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Fixture {
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic(name: 'reset');
  final load = Logic(name: 'load');
  final advance = Logic(name: 'advance');
  final consumeCompletion = Logic(name: 'consumeCompletion');
  final AssociativeInvalidationRequest request;
  late final AssociativeInvalidator dut;

  _Fixture(int entryCount)
      : request = AssociativeInvalidationRequest(entryCount: entryCount) {
    dut = AssociativeInvalidator(
      clk: clk,
      reset: reset,
      load: load,
      request: request,
      advance: StaticOrRuntimeParameter.runtime(advance, name: 'advance'),
      consumeCompletion: StaticOrRuntimeParameter.runtime(consumeCompletion,
          name: 'consumeCompletion'),
    );
  }

  Future<void> start() async {
    await dut.build();
    unawaited(Simulator.run());
    reset.inject(1);
    load.inject(0);
    advance.inject(0);
    consumeCompletion.inject(0);
    request.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    reset.inject(0);
    await clk.nextNegedge;
  }

  /// Lets offers injected at this timestamp propagate before sampling.
  Future<void> settle() async {
    final settled = Completer<void>();
    Simulator.registerAction(Simulator.time + 1, settled.complete);
    await settled.future;
  }

  Future<void> submit({int mask = 0, bool all = false}) async {
    request.entryMask.inject(mask);
    request.invalidateAll.inject(all ? 1 : 0);
    load.inject(1);
    await settle();
    expect(dut.loadAccepted.value, LogicValue.one);
    await clk.nextPosedge;
    load.inject(0);
    await clk.nextNegedge;
  }

  /// Acknowledges each update, stalling one cycle before each, and returns
  /// the indices in order.
  Future<List<int>> drain() async {
    final indices = <int>[];
    while (dut.updateValid.value == LogicValue.one) {
      final held = dut.updateIndex.value.toInt();
      await clk.nextPosedge;
      await clk.nextNegedge;
      expect(dut.updateIndex.value.toInt(), held,
          reason: 'an unacknowledged update must remain stable');
      expect(dut.canLoad.value, LogicValue.zero);
      indices.add(held);
      advance.inject(1);
      await clk.nextPosedge;
      advance.inject(0);
      await clk.nextNegedge;
    }
    return indices;
  }

  Future<void> retireCompletion() async {
    expect(dut.completionValid.value, LogicValue.one);
    expect(dut.canLoad.value, LogicValue.zero,
        reason: 'a pending completion blocks the next request');
    consumeCompletion.inject(1);
    await clk.nextPosedge;
    consumeCompletion.inject(0);
    await clk.nextNegedge;
    expect(dut.completionValid.value, LogicValue.zero);
    expect(dut.canLoad.value, LogicValue.one);
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('emits selected entries in ascending order, then completes', () async {
    final fixture = _Fixture(5);
    await fixture.start();
    expect(fixture.dut.canLoad.value, LogicValue.one);
    expect(fixture.dut.completionMode,
        AssociativeBulkOperationCompletion.afterAllUpdates);

    await fixture.submit(mask: 0x16);
    expect(fixture.dut.busy.value, LogicValue.one);
    expect(fixture.dut.completionValid.value, LogicValue.zero);
    expect(await fixture.drain(), [1, 2, 4]);
    await fixture.retireCompletion();

    await fixture.submit(all: true);
    expect(await fixture.drain(), [0, 1, 2, 3, 4]);
    await fixture.retireCompletion();
    await Simulator.endSimulation();
  });

  test('an empty request completes without an update', () async {
    final fixture = _Fixture(4);
    await fixture.start();
    await fixture.submit();
    expect(fixture.dut.updateValid.value, LogicValue.zero);
    await fixture.retireCompletion();
    await Simulator.endSimulation();
  });

  test('a single entry and the highest power-of-two index are reachable',
      () async {
    for (final (entries, mask, expected) in [
      (1, 0x1, [0]),
      (8, 0x80, [7]),
    ]) {
      final fixture = _Fixture(entries);
      await fixture.start();
      await fixture.submit(mask: mask);
      expect(await fixture.drain(), expected);
      await fixture.retireCompletion();
      await Simulator.endSimulation();
      await Simulator.reset();
    }
  });
}
