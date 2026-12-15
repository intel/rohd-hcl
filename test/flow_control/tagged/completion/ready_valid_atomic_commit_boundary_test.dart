// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_atomic_commit_boundary_test.dart
// Tests for Ready Valid Atomic Commit Boundary.
//
// 2026 September 6
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _CommitPipeline extends Module {
  _CommitPipeline({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Logic> upstream,
    required ReadyValidInterface<Logic> downstream,
    required ReadyValidInterface<Logic> effect,
  }) {
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final input = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'input_$original');
    final output = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'output_$original');
    final effectOutput = addPairInterface(effect, PairRole.provider,
        uniquify: (original) => 'effect_$original');
    final candidate = IrrevocableReadyValidInterface(Logic(width: 8));
    final committed = ReadyThenValidInterface(Logic(width: 8));
    final committedEffect = ReadyThenValidInterface(Logic(width: 8));
    ReadyValidRegister(
        clk: localClk,
        reset: localReset,
        upstream: input,
        downstream: candidate,
        name: 'ingress');
    ReadyValidAtomicCommitBoundary(
      clk: localClk,
      reset: localReset,
      candidate: candidate,
      commitOutput: committed,
      effects: [
        ReadyValidAtomicCommitEffect<Logic, Logic>(
          downstream: committedEffect,
          requiredWhen: (_) => Const(1),
          writeData: (data, value, _) => data.gets(value),
          definitionIdentity: 'value',
        ),
      ],
      name: 'commit_boundary',
    );
    ReadyValidRegister(
        clk: localClk,
        reset: localReset,
        upstream: committed,
        downstream: output,
        name: 'egress');
    ReadyValidRegister(
        clk: localClk,
        reset: localReset,
        upstream: committedEffect,
        downstream: effectOutput,
        name: 'effect_egress');
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  for (final invalidBoundary in ['commit', 'effect']) {
    test('rejects valid-dependent $invalidBoundary consumers', () {
      final candidate = ReadyAndValidInterface(Logic(width: 8));
      final commitOutput = ReadyValidInterface(Logic(width: 8),
          contract: invalidBoundary == 'commit'
              ? ReadyValidContract.validThenReady
              : ReadyValidContract.readyThenValid);
      final effect = ValidThenReadyInterface(Logic(width: 8));
      expect(
          () => ReadyValidAtomicCommitBoundary<Logic>(
                clk: Logic(),
                reset: Logic(),
                candidate: candidate,
                commitOutput: commitOutput,
                effects: invalidBoundary == 'effect'
                    ? [
                        ReadyValidAtomicCommitEffect<Logic, Logic>(
                          downstream: effect,
                          requiredWhen: (_) => Const(1),
                          writeData: (data, value, _) => data.gets(value),
                          definitionIdentity: 'value',
                        ),
                      ]
                    : [],
              ),
          throwsArgumentError);
    });
  }

  test('composes registered ingress and egress with valid-first consumers',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyThenValidInterface(Logic(width: 8));
    final downstream = IrrevocableReadyValidInterface(Logic(width: 8));
    final effect = IrrevocableReadyValidInterface(Logic(width: 8));
    final allowOutput = Logic();
    downstream.ready <= allowOutput & downstream.valid;
    effect.ready <= allowOutput & effect.valid;
    final pipeline = _CommitPipeline(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        effect: effect);
    await pipeline.build();
    expect(pipeline.dumpSystemVerilog(),
        contains('ReadyValidAtomicCommitBoundary'));
    unawaited(Simulator.run());
    reset.inject(1);
    upstream.valid.inject(0);
    upstream.data.inject(0);
    allowOutput.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    for (final value in [0x31, 0x32]) {
      upstream.valid.inject(1);
      upstream.data.inject(value);
      await clk.nextNegedge;
      expect(upstream.ready.value, LogicValue.one);
      await clk.nextPosedge;
    }
    upstream.valid.inject(0);
    for (var cycle = 0; cycle < 5; cycle++) {
      await clk.nextPosedge;
    }
    expect(downstream.valid.value, LogicValue.one);
    expect(effect.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0x31);
    expect(effect.data.value.toInt(), 0x31);
    await clk.nextPosedge;
    expect(downstream.data.value.toInt(), 0x31);
    expect(effect.data.value.toInt(), 0x31);
    allowOutput.inject(1);
    final received = <int>[];
    final effects = <int>[];
    for (var cycle = 0; cycle < 6; cycle++) {
      await clk.nextNegedge;
      if (downstream.accepted.value == LogicValue.one) {
        received.add(downstream.data.value.toInt());
      }
      if (effect.accepted.value == LogicValue.one) {
        effects.add(effect.data.value.toInt());
      }
      await clk.nextPosedge;
    }
    expect(received, [0x31, 0x32]);
    expect(effects, received);
    await Simulator.endSimulation();
  });

  // The candidate is captured while a typed side effect is blocked, then all
  // channels become valid together only when the side effect can accept.
  test('holds and commits heterogeneous effects atomically', () async {
    final clk = Logic();
    final reset = Logic();
    final candidate = IrrevocableReadyValidInterface(Logic(width: 4));
    final commitOutput = ReadyThenValidInterface(candidate.data.clone());
    final tagRelease =
        ReadyAndValidInterface(TagRelease(tagWidth: 4, name: 'release'));
    final boundary = ReadyValidAtomicCommitBoundary<Logic>(
      clk: clk,
      reset: reset,
      candidate: candidate,
      commitOutput: commitOutput,
      effects: [
        ReadyValidAtomicCommitEffect<Logic, TagRelease>(
          downstream: tagRelease,
          requiredWhen: (_) => Const(1),
          writeData: (effect, value, _) {
            effect.tag <= value;
          },
          definitionIdentity: 'tagRelease',
        ),
      ],
      name: 'atomic_commit_test',
    );
    await boundary.build();
    expect(
      boundary.dumpSystemVerilog(),
      contains('module ReadyValidAtomicCommitBoundary_'),
    );

    clk.inject(0);
    reset.inject(1);
    candidate.valid.inject(0);
    candidate.data.inject(0);
    commitOutput.ready.inject(1);
    tagRelease.ready.inject(0);
    await Simulator.tick();
    clk.inject(1);
    await Simulator.tick();
    clk.inject(0);
    reset.inject(0);
    await Simulator.tick();

    candidate.data.inject(5);
    candidate.valid.inject(1);
    await Simulator.tick();
    expect(candidate.accepted.value, LogicValue.one);
    expect(boundary.captured.value, LogicValue.one);
    clk.inject(1);
    await Simulator.tick();
    clk.inject(0);
    candidate.valid.inject(0);
    await Simulator.tick();

    expect(boundary.occupied.value, LogicValue.one);
    expect(commitOutput.valid.value, LogicValue.zero);
    expect(tagRelease.valid.value, LogicValue.zero);
    expect(commitOutput.data.value.toInt(), 5);
    expect(tagRelease.data.tag.value.toInt(), 5);

    tagRelease.ready.inject(1);
    await Simulator.tick();
    expect(commitOutput.valid.value, LogicValue.one);
    expect(tagRelease.valid.value, LogicValue.one);
    expect(commitOutput.accepted.value, LogicValue.one);
    expect(tagRelease.accepted.value, LogicValue.one);
    clk.inject(1);
    await Simulator.tick();
    clk.inject(0);
    await Simulator.tick();

    expect(boundary.occupied.value, LogicValue.zero);
    expect(commitOutput.valid.value, LogicValue.zero);
    expect(tagRelease.valid.value, LogicValue.zero);
  });

  // An effect disabled by candidate policy must not hold up the other commit
  // channels, while flush must discard an already captured candidate.
  test('skips disabled effects and blocks new candidates during flush',
      () async {
    final clk = Logic();
    final reset = Logic();
    final candidate = ReadyValidInterface(Logic(width: 4));
    final commitOutput = ReadyThenValidInterface(candidate.data.clone());
    final optionalEffect = ReadyAndValidInterface(Logic(width: 4));
    final flush = Logic();
    final boundary = ReadyValidAtomicCommitBoundary<Logic>(
      clk: clk,
      reset: reset,
      candidate: candidate,
      commitOutput: commitOutput,
      effects: [
        ReadyValidAtomicCommitEffect<Logic, Logic>(
          downstream: optionalEffect,
          requiredWhen: (value) => value[0],
          writeData: (effect, value, _) {
            effect <= value;
          },
          definitionIdentity: 'optional',
        ),
      ],
      flush: flush,
      name: 'atomic_commit_flush_test',
    );
    await boundary.build();

    clk.inject(0);
    reset.inject(1);
    flush.inject(0);
    candidate.valid.inject(0);
    candidate.data.inject(0);
    commitOutput.ready.inject(1);
    optionalEffect.ready.inject(0);
    await Simulator.tick();
    clk.inject(1);
    await Simulator.tick();
    clk.inject(0);
    reset.inject(0);
    await Simulator.tick();

    candidate.data.inject(4);
    candidate.valid.inject(1);
    await Simulator.tick();
    clk.inject(1);
    await Simulator.tick();
    clk.inject(0);
    candidate.valid.inject(0);
    await Simulator.tick();

    expect(boundary.occupied.value, LogicValue.one);
    expect(commitOutput.valid.value, LogicValue.one);
    expect(optionalEffect.valid.value, LogicValue.zero);
    clk.inject(1);
    await Simulator.tick();
    clk.inject(0);
    await Simulator.tick();
    expect(boundary.occupied.value, LogicValue.zero);

    candidate.data.inject(7);
    candidate.valid.inject(1);
    await Simulator.tick();
    clk.inject(1);
    await Simulator.tick();
    clk.inject(0);
    candidate.valid.inject(0);
    await Simulator.tick();
    expect(boundary.occupied.value, LogicValue.one);

    flush.inject(1);
    candidate.data.inject(5);
    candidate.valid.inject(1);
    await Simulator.tick();
    expect(candidate.ready.value, LogicValue.zero);
    expect(boundary.captured.value, LogicValue.zero);
    expect(commitOutput.valid.value, LogicValue.zero);
    expect(optionalEffect.valid.value, LogicValue.zero);
    clk.inject(1);
    await Simulator.tick();
    clk.inject(0);
    flush.inject(0);
    await Simulator.tick();
    expect(boundary.occupied.value, LogicValue.zero);
    expect(candidate.ready.value, LogicValue.one);
    expect(boundary.captured.value, LogicValue.one);
  });

  // A replay key suppresses a still-offered committed transaction but permits
  // a new key without requiring a flush.
  test('suppresses replayed committed candidates', () async {
    final clk = Logic();
    final reset = Logic();
    final candidate = IrrevocableReadyValidInterface(Logic(width: 4));
    final commitOutput = ReadyThenValidInterface(candidate.data.clone());
    ReadyValidAtomicCommitBoundary<Logic> build(
            {String policyIdentity = 'default'}) =>
        ReadyValidAtomicCommitBoundary<Logic>(
          clk: clk,
          reset: reset,
          candidate: candidate,
          commitOutput: commitOutput,
          replayKey: (value) => value.getRange(1, 3),
          policyIdentity: policyIdentity,
          name: 'atomic_commit_replay_test',
        );
    expect(build, throwsArgumentError);
    final boundary = build(policyIdentity: 'middleBits');
    await boundary.build();

    clk.inject(0);
    reset.inject(1);
    candidate.valid.inject(0);
    candidate.data.inject(0);
    commitOutput.ready.inject(1);
    await Simulator.tick();
    clk.inject(1);
    await Simulator.tick();
    clk.inject(0);
    reset.inject(0);
    await Simulator.tick();

    candidate.data.inject(6);
    candidate.valid.inject(1);
    await Simulator.tick();
    clk.inject(1);
    await Simulator.tick();
    clk.inject(0);
    await Simulator.tick();
    expect(commitOutput.valid.value, LogicValue.one);
    clk.inject(1);
    await Simulator.tick();
    clk.inject(0);
    await Simulator.tick();

    expect(boundary.occupied.value, LogicValue.zero);
    expect(candidate.ready.value, LogicValue.one);
    expect(boundary.captured.value, LogicValue.zero);
    candidate.data.inject(4);
    await Simulator.tick();
    expect(boundary.captured.value, LogicValue.one);
  });
}
