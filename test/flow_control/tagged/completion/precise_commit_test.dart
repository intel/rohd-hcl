// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// precise_commit_test.dart
// Tests for Precise Commit.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('passes normal architectural commit effects', () async {
    final candidate = _event();
    final gate = PreciseCommitEffectGate(candidate);
    await gate.build();

    _inject(candidate, trap: 0, interrupt: 0);
    await Simulator.tick();

    expect(gate.suppressNormalEffects.value, LogicValue.zero);
    expect(gate.normalized.architecturalWrite.value, LogicValue.one);
    expect(gate.normalized.staleRelease.value, LogicValue.one);
    expect(gate.normalized.storeCommit.value, LogicValue.one);
    expect(gate.normalized.statusWriteMask.value.toInt(), 7);
    expect(gate.normalized.redirect.value, LogicValue.zero);
  });

  test('suppresses normal effects and forces redirect for a trap', () async {
    final candidate = _event();
    final gate = PreciseCommitEffectGate(candidate);
    await gate.build();

    _inject(candidate, trap: 1, interrupt: 0);
    await Simulator.tick();

    expect(gate.suppressNormalEffects.value, LogicValue.one);
    expect(gate.normalized.architecturalWrite.value, LogicValue.zero);
    expect(gate.normalized.staleRelease.value, LogicValue.zero);
    expect(gate.normalized.storeCommit.value, LogicValue.zero);
    expect(gate.normalized.statusWriteMask.value.toInt(), 0);
    expect(gate.normalized.trap.value, LogicValue.one);
    expect(gate.normalized.cause.value.toInt(), 5);
    expect(gate.normalized.trapValue.value.toInt(), 0x1234);
    expect(gate.normalized.redirect.value, LogicValue.one);
    expect(gate.normalized.redirectTarget.value.toInt(), 0x8000);
  });

  test('authorizes only a non-trapping store commit atomically', () async {
    final commit = ReadyAndValidInterface(_event());
    final storeCommit = ReadyAndValidInterface(TagRelease(tagWidth: 6));
    final boundary = PreciseStoreCommitBoundary<Logic>(
        commit: commit,
        storeCommit: storeCommit,
        isStore: (_) => Const(1),
        storePredicateName: 'alwaysStore');
    await boundary.build();

    _inject(commit.data, trap: 0, interrupt: 0);
    commit.valid.inject(1);
    storeCommit.ready.inject(0);
    await Simulator.tick();
    expect(commit.ready.value, LogicValue.zero);
    expect(storeCommit.valid.value, LogicValue.one);

    storeCommit.ready.inject(1);
    await Simulator.tick();
    expect(commit.accepted.value, LogicValue.one);
    expect(storeCommit.accepted.value, LogicValue.one);
    expect(storeCommit.data.tag.value.toInt(), 9);

    _inject(commit.data, trap: 1, interrupt: 0);
    storeCommit.ready.inject(0);
    await Simulator.tick();
    expect(commit.ready.value, LogicValue.one);
    expect(storeCommit.valid.value, LogicValue.zero);
  });
}

PreciseCommitEvent<Logic> _event() => PreciseCommitEvent(
      Logic(name: 'metadata', width: 8),
      logicalDestinationWidth: 5,
      physicalDestinationWidth: 8,
      storeTagWidth: 6,
      statusDomainCount: 3,
      causeWidth: 6,
      addressWidth: 32,
    );

void _inject(PreciseCommitEvent<Logic> event,
    {required int trap, required int interrupt}) {
  event.metadata.inject(0xaa);
  event.architecturalWrite.inject(1);
  event.logicalDestination.inject(3);
  event.physicalDestination.inject(40);
  event.stalePhysicalDestination.inject(12);
  event.staleRelease.inject(1);
  event.storeCommit.inject(1);
  event.storeTag.inject(9);
  event.statusWriteMask.inject(7);
  event.trap.inject(trap);
  event.interrupt.inject(interrupt);
  event.cause.inject(5);
  event.trapValue.inject(0x1234);
  event.redirect.inject(0);
  event.redirectTarget.inject(0x8000);
}
