// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_atomic_commit_boundary_test.dart
// Tests for Ready Valid Atomic Commit Boundary.
//
// 2026 September 6
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  // The candidate is captured while a typed side effect is blocked, then all
  // channels become valid together only when the side effect can accept.
  test('holds and commits heterogeneous effects atomically', () async {
    final clk = Logic();
    final reset = Logic();
    final candidate = IrrevocableReadyValidInterface(Logic(width: 4));
    final commitOutput = IrrevocableReadyValidInterface(candidate.data.clone());
    final tagRelease =
        ReadyValidInterface(TagRelease(tagWidth: 4, name: 'release'));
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
    final commitOutput = ReadyValidInterface(candidate.data.clone());
    final optionalEffect = ReadyValidInterface(Logic(width: 4));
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
    final commitOutput = IrrevocableReadyValidInterface(candidate.data.clone());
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
