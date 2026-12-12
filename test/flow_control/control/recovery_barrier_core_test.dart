// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// recovery_barrier_core_test.dart
// Tests for the protocol-neutral recovery barrier core.
//
// 2026 December 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Context extends LogicStructure {
  _Context({String? name})
      : super(
          [Logic(name: 'cause', width: 3), Logic(name: 'tag', width: 5)],
          name: name ?? 'context',
        );

  @override
  _Context clone({String? name}) => _Context(name: name ?? this.name);
}

class _Bench {
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic();
  final Logic request = Logic();
  final Logic requestContext = Logic(name: 'requestContext', width: 8);
  final Logic participantReady;
  final Logic participantDone;
  final Logic participantFailed;
  final Logic complete = Logic();
  late final RecoveryBarrier<Logic> barrier;

  _Bench({int participants = 2})
      : participantReady = Logic(width: participants),
        participantDone = Logic(width: participants),
        participantFailed = Logic(width: participants) {
    barrier = RecoveryBarrier<Logic>(
      clk: clk,
      reset: reset,
      request: request,
      requestContext: requestContext,
      participantReady: participantReady,
      participantDone: participantDone,
      participantFailed: participantFailed,
      complete: complete,
    );
  }

  Future<void> start() async {
    await barrier.build();
    unawaited(Simulator.run());
    reset.inject(1);
    request.inject(0);
    requestContext.inject(0);
    participantReady.inject(0);
    participantDone.inject(0);
    participantFailed.inject(0);
    complete.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    reset.inject(0);
  }

  /// Drives one cycle of actions and returns at the next negative edge.
  Future<void> step({bool request = false, bool complete = false}) async {
    this.request.inject(request ? 1 : 0);
    this.complete.inject(complete ? 1 : 0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    this.request.inject(0);
    this.complete.inject(0);
  }
}

void main() {
  tearDown(Simulator.reset);

  test('sequences quiesce, start, recovery, and completion', () async {
    final bench = _Bench();
    final barrier = bench.barrier;
    await bench.start();
    expect(barrier.canRequest.value, LogicValue.one);
    expect(barrier.quiesce.value, LogicValue.zero);

    bench.requestContext.put(0x55);
    bench.request.put(1);
    expect(barrier.quiesce.value, LogicValue.one,
        reason: 'An offered request quiesces in the same cycle.');
    expect(barrier.busy.value, LogicValue.zero);
    await bench.step(request: true);
    bench.requestContext.put(0);
    expect(barrier.canRequest.value, LogicValue.zero);
    expect(barrier.busy.value, LogicValue.one);
    expect(barrier.quiesce.value, LogicValue.one);
    expect(barrier.context.value.toInt(), 0x55);

    bench.participantReady.put(1);
    bench.participantFailed.put(2);
    expect(barrier.start.value, LogicValue.zero);
    expect(barrier.failedParticipants.value.toInt(), 2);
    await bench.step();
    bench.participantFailed.put(0);
    expect(barrier.failedParticipants.value.toInt(), 2);

    bench.participantReady.put(3);
    expect(barrier.start.value, LogicValue.one);
    await bench.step();
    expect(barrier.start.value, LogicValue.zero,
        reason: 'Start pulses for exactly the readiness cycle.');
    expect(barrier.active.value, LogicValue.one);

    bench.participantDone.put(1);
    await bench.step();
    bench.participantDone.put(0);
    expect(barrier.active.value, LogicValue.one);
    expect(barrier.completedParticipants.value.toInt(), 1,
        reason: 'A one-cycle done pulse remains accumulated.');
    expect(barrier.completionValid.value, LogicValue.zero);

    bench.participantDone.put(2);
    await bench.step();
    bench.participantDone.put(0);
    expect(barrier.active.value, LogicValue.zero);
    expect(barrier.completionValid.value, LogicValue.one);

    await bench.step();
    expect(barrier.completionValid.value, LogicValue.one,
        reason: 'The completion is offered until it is taken.');
    expect(barrier.context.value.toInt(), 0x55);
    expect(barrier.quiesce.value, LogicValue.one);
    expect(barrier.failedParticipants.value.toInt(), 2);

    await bench.step(complete: true);
    expect(barrier.canRequest.value, LogicValue.one);
    expect(barrier.busy.value, LogicValue.zero);
    expect(barrier.quiesce.value, LogicValue.zero);
    expect(barrier.completionValid.value, LogicValue.zero);
    expect(barrier.failedParticipants.value.toInt(), 0);
    expect(barrier.completedParticipants.value.toInt(), 0);

    await Simulator.endSimulation();
  });

  test('ignores actions offered while their conditions are low', () async {
    final bench = _Bench(participants: 1);
    final barrier = bench.barrier;
    await bench.start();

    // An idle barrier offers no completion, so a complete changes nothing.
    expect(barrier.completionValid.value, LogicValue.zero);
    await bench.step(complete: true);
    expect(barrier.canRequest.value, LogicValue.one);

    bench.requestContext.put(0x11);
    await bench.step(request: true);
    expect(barrier.context.value.toInt(), 0x11);

    // A busy barrier neither replaces its context nor completes early.
    bench.requestContext.put(0x22);
    expect(barrier.canRequest.value, LogicValue.zero);
    await bench.step(request: true, complete: true);
    expect(barrier.context.value.toInt(), 0x11);
    expect(barrier.busy.value, LogicValue.one);
    expect(barrier.active.value, LogicValue.zero);

    bench.participantReady.put(1);
    await bench.step(request: true, complete: true);
    expect(barrier.active.value, LogicValue.one);
    await bench.step(request: true, complete: true);
    expect(barrier.active.value, LogicValue.one);

    bench.participantDone.put(1);
    await bench.step();
    expect(barrier.completionValid.value, LogicValue.one);
    await bench.step(request: true);
    expect(barrier.completionValid.value, LogicValue.one);
    expect(barrier.context.value.toInt(), 0x11);

    await Simulator.endSimulation();
  });

  test('one participant ready and done in the start cycle completes', () async {
    final bench = _Bench(participants: 1);
    final barrier = bench.barrier;
    await bench.start();
    bench.requestContext.put(0x7);
    await bench.step(request: true);

    bench.participantReady.put(1);
    bench.participantDone.put(1);
    expect(barrier.start.value, LogicValue.one);
    await bench.step();
    bench.participantReady.put(0);
    bench.participantDone.put(0);
    expect(barrier.active.value, LogicValue.one);
    expect(barrier.completedParticipants.value.toInt(), 1,
        reason: 'A done bit in the start cycle is counted.');

    await bench.step();
    expect(barrier.active.value, LogicValue.zero);
    expect(barrier.completionValid.value, LogicValue.one);
    expect(barrier.context.value.toInt(), 0x7);

    await Simulator.endSimulation();
  });

  test('builds beneath a parent-owned hardware boundary', () async {
    final harness = _RecoveryBarrierHarness();
    await harness.build();

    final core =
        harness.subModules.whereType<RecoveryBarrier<_Context>>().single;
    expect(
      core.inputs.keys,
      containsAll(['request', 'requestContext', 'complete']),
    );
    expect(core.context, isA<_Context>());
    expect(harness.dumpSystemVerilog(),
        contains('module RecoveryBarrier_P2_W8 ('));
  });

  test('rejects participant vectors of different widths', () {
    expect(
      () => RecoveryBarrier<Logic>(
        clk: Logic(),
        reset: Logic(),
        request: Logic(),
        requestContext: Logic(width: 8),
        participantReady: Logic(width: 2),
        participantDone: Logic(),
        participantFailed: Logic(width: 2),
        complete: Logic(),
      ),
      throwsArgumentError,
    );
  });
}

class _RecoveryBarrierHarness extends Module {
  _RecoveryBarrierHarness() : super(definitionName: 'RecoveryBarrierHarness') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final request = addInput('request', Logic());
    final requestContext = addTypedInput('requestContext', _Context());
    final participantReady =
        addInput('participantReady', Logic(width: 2), width: 2);
    final participantDone =
        addInput('participantDone', Logic(width: 2), width: 2);
    final participantFailed =
        addInput('participantFailed', Logic(width: 2), width: 2);
    final complete = addInput('complete', Logic());
    final barrier = RecoveryBarrier<_Context>(
      clk: clk,
      reset: reset,
      request: request,
      requestContext: requestContext,
      participantReady: participantReady,
      participantDone: participantDone,
      participantFailed: participantFailed,
      complete: complete,
    );
    addOutput('canRequest') <= barrier.canRequest;
    addOutput('completionValid') <= barrier.completionValid;
    addOutput('recoveryContext', width: barrier.context.width) <=
        barrier.context;
    addOutput('quiesce') <= barrier.quiesce;
    addOutput('start') <= barrier.start;
  }
}
