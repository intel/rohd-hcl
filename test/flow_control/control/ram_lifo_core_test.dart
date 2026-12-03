// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ram_lifo_core_test.dart
// Tests for the protocol-neutral memory-backed stack core.
//
// 2026 December 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Bench {
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic();
  final Logic push = Logic();
  final Logic pushData = Logic(width: 8);
  final Logic pop = Logic();
  final Logic replaceTop = Logic();
  final Logic replaceTopData = Logic(width: 8);
  late final RamLifo<Logic> stack;

  _Bench({required int depth, int memoryReadLatency = 1}) {
    stack = RamLifo<Logic>(
      clk: clk,
      reset: reset,
      push: push,
      pushData: pushData,
      pop: pop,
      replaceTop: replaceTop,
      replaceTopData: replaceTopData,
      depth: depth,
      memoryReadLatency: memoryReadLatency,
      memoryFunctor: synchronousRegisterFileFunctor,
    );
  }

  Future<void> start() async {
    await stack.build();
    unawaited(Simulator.run());
    reset.inject(1);
    push.inject(0);
    pushData.inject(0);
    pop.inject(0);
    replaceTop.inject(0);
    replaceTopData.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    reset.inject(0);
  }

  /// Drives one cycle of actions and returns to the next negative edge.
  Future<void> step({int? push, bool pop = false, int? replaceTop}) async {
    this.push.inject(push == null ? 0 : 1);
    pushData.inject(push ?? 0);
    this.pop.inject(pop ? 1 : 0);
    this.replaceTop.inject(replaceTop == null ? 0 : 1);
    replaceTopData.inject(replaceTop ?? 0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    // Conditions depend combinationally on the actions, so the actions are
    // withdrawn immediately for the caller's checks.
    this.push.put(0);
    this.pop.put(0);
    this.replaceTop.put(0);
  }

  int get occupancy => stack.occupancy.value.toInt();

  /// The offered top entry, or null while none is offered.
  int? get top =>
      stack.topValid.value.toBool() ? stack.topData.value.toInt() : null;
}

void main() {
  tearDown(Simulator.reset);

  test('pops in reverse order and refills the top from memory', () async {
    final bench = _Bench(depth: 4);
    await bench.start();
    expect(bench.stack.empty.value, LogicValue.one);
    expect(bench.top, isNull);

    for (final value in [0x11, 0x22, 0x33]) {
      await bench.step(push: value);
      expect(bench.top, value);
    }
    expect(bench.occupancy, 3);

    for (final below in [0x22, 0x11]) {
      await bench.step(pop: true);
      // The entry below is read, buffered, and then loaded into the cache.
      expect(bench.top, isNull);
      expect(bench.stack.empty.value, LogicValue.zero);
      await bench.step();
      expect(bench.top, isNull);
      await bench.step();
      expect(bench.top, below);
    }

    // The last entry leaves nothing to refill.
    await bench.step(pop: true);
    expect(bench.top, isNull);
    expect(bench.stack.empty.value, LogicValue.one);

    await Simulator.endSimulation();
  });

  test('withholds a push while a refill read awaits its response', () async {
    final bench = _Bench(depth: 4, memoryReadLatency: 2);
    await bench.start();
    await bench.step(push: 0x11);
    await bench.step(push: 0x22);

    await bench.step(pop: true);
    expect(bench.stack.canPush.value, LogicValue.zero);
    await bench.step(push: 0x33);
    expect(bench.occupancy, 1);
    expect(bench.top, isNull);

    await bench.step();
    await bench.step();
    expect(bench.top, 0x11);

    await Simulator.endSimulation();
  });

  test('withholds a push until the refilled top is offered', () async {
    final bench = _Bench(depth: 4);
    await bench.start();
    await bench.step(push: 0x11);
    await bench.step(push: 0x22);
    await bench.step(push: 0x33);
    await bench.step(pop: true);

    // A push offered in every cycle of the refill is taken only afterwards.
    while (bench.top == null) {
      expect(bench.stack.canPush.value, LogicValue.zero);
      await bench.step(push: 0x44);
      expect(bench.occupancy, 2);
    }
    expect(bench.top, 0x22);
    await bench.step(push: 0x44);

    final popped = <int>[];
    for (var cycle = 0; cycle < 12 && popped.length < 3; cycle++) {
      final top = bench.top;
      if (top != null) {
        popped.add(top);
      }
      await bench.step(pop: top != null);
    }
    expect(popped, [0x44, 0x22, 0x11]);
    expect(bench.occupancy, 0);

    await Simulator.endSimulation();
  });

  test('ignores actions offered while their conditions are low', () async {
    final bench = _Bench(depth: 2);
    await bench.start();

    // An empty stack offers no top to pop or replace.
    expect(bench.stack.topValid.value, LogicValue.zero);
    expect(bench.stack.canReplaceTop!.value, LogicValue.zero);
    await bench.step(pop: true, replaceTop: 0x55);
    expect(bench.occupancy, 0);
    expect(bench.top, isNull);

    await bench.step(push: 0x11);
    await bench.step(push: 0x22);
    expect(bench.stack.full.value, LogicValue.one);

    // A full stack takes no push without a pop.
    expect(bench.stack.canPush.value, LogicValue.zero);
    await bench.step(push: 0x33);
    expect(bench.occupancy, 2);
    expect(bench.top, 0x22);

    await Simulator.endSimulation();
  });

  test('a same-cycle pop funds a push at a depth of one', () async {
    final bench = _Bench(depth: 1);
    await bench.start();
    await bench.step(push: 0x11);
    expect(bench.stack.full.value, LogicValue.one);

    expect(bench.stack.canPush.value, LogicValue.zero);
    bench.pop.put(1);
    expect(bench.stack.canPush.value, LogicValue.one);
    await bench.step(push: 0x22, pop: true);

    // The top is exchanged in place, with no refill gap.
    expect(bench.occupancy, 1);
    expect(bench.top, 0x22);

    await Simulator.endSimulation();
  });

  test('replaceTop overwrites the top and yields to push and pop', () async {
    final bench = _Bench(depth: 4);
    await bench.start();
    await bench.step(push: 0x11);
    await bench.step(push: 0x22);

    expect(bench.stack.canReplaceTop!.value, LogicValue.one);
    await bench.step(replaceTop: 0x33);
    expect(bench.occupancy, 2);
    expect(bench.top, 0x33);

    bench.push.put(1);
    expect(bench.stack.canReplaceTop!.value, LogicValue.zero);
    bench.push.put(0);
    bench.pop.put(1);
    expect(bench.stack.canReplaceTop!.value, LogicValue.zero);

    // The pop is taken and the concurrent replacement is not.
    await bench.step(pop: true, replaceTop: 0x44);
    expect(bench.occupancy, 1);
    await bench.step();
    await bench.step();
    expect(bench.top, 0x11);

    await Simulator.endSimulation();
  });

  test('builds beneath a parent-owned hardware boundary', () async {
    final harness = _RamLifoHarness();
    await harness.build();

    final core = harness.subModules.whereType<RamLifo<Logic>>().single;
    expect(
      core.inputs.keys,
      containsAll(['push', 'pushData', 'pop', 'replaceTop', 'replaceTopData']),
    );
    expect(
      harness.dumpSystemVerilog(),
      contains('module RamLifo_D3_L1_UreadFirst_S'),
    );
  });

  test('rejects an incomplete replacement action and a non-positive depth', () {
    RamLifo<Logic> stack({int depth = 2, Logic? replaceTop}) => RamLifo<Logic>(
          clk: Logic(),
          reset: Logic(),
          push: Logic(),
          pushData: Logic(width: 8),
          pop: Logic(),
          replaceTop: replaceTop,
          depth: depth,
          memoryFunctor: synchronousRegisterFileFunctor,
        );

    expect(() => stack(replaceTop: Logic()), throwsArgumentError);
    expect(() => stack(depth: 0), throwsArgumentError);
    expect(stack().canReplaceTop, isNull);
  });
}

class _RamLifoHarness extends Module {
  _RamLifoHarness() : super(definitionName: 'RamLifoHarness') {
    final stack = RamLifo<Logic>(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      push: addInput('push', Logic()),
      pushData: addInput('pushData', Logic(width: 8), width: 8),
      pop: addInput('pop', Logic()),
      replaceTop: addInput('replaceTop', Logic()),
      replaceTopData: addInput('replaceTopData', Logic(width: 8), width: 8),
      depth: 3,
      memoryFunctor: synchronousRegisterFileFunctor,
    );
    addOutput('canPush') <= stack.canPush;
    addOutput('canReplaceTop') <= stack.canReplaceTop!;
    addOutput('topValid') <= stack.topValid;
    addOutput('topData', width: stack.topData.width) <= stack.topData;
    addOutput('occupancy', width: stack.occupancy.width) <= stack.occupancy;
  }
}
