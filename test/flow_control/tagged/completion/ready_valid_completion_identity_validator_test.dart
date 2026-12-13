// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_completion_identity_validator_test.dart
// Tests for Ready Valid Completion Identity Validator.
//
// 2026 September 6
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('passes current completions and consumes stale identities', () async {
    final upstream = ReadyAndValidInterface(
      GenerationalTag(
        tagWidth: 3,
        generationWidth: 2,
        name: 'completion',
      ),
    );
    final liveGenerations = [
      Logic(width: 2, name: 'generation0'),
      Logic(width: 2, name: 'generation1'),
      Logic(width: 2, name: 'generation2'),
      Logic(width: 2, name: 'generation3'),
    ];
    final liveMask = Logic(width: 4, name: 'liveMask');
    final downstream = ReadyAndValidInterface(
      GenerationalTag(
        tagWidth: 3,
        generationWidth: 2,
        name: 'validatedCompletion',
      ),
    );
    final validator = ReadyValidCompletionIdentityValidator(
      upstream: upstream,
      downstream: downstream,
      liveGenerations: liveGenerations,
      liveMask: liveMask,
      identityOf: (completion) => (
        index: completion.tag,
        generation: completion.generation,
      ),
    );
    await validator.build();

    upstream.valid.inject(1);
    upstream.data.tag.inject(1);
    upstream.data.generation.inject(2);
    liveMask.inject(0x3);
    liveGenerations[0].inject(1);
    liveGenerations[1].inject(2);
    liveGenerations[2].inject(0);
    liveGenerations[3].inject(0);
    downstream.ready.inject(1);
    await Simulator.tick();

    expect(validator.identityValid.value, LogicValue.one);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.accepted.value, LogicValue.one);
    expect(validator.accepted.value, LogicValue.one);
    expect(validator.stale.value, LogicValue.zero);
    expect(validator.invalidIndex.value, LogicValue.zero);
    expect(validator.downstream.data.tag.value.toInt(), 1);

    upstream.data.generation.inject(1);
    downstream.ready.inject(0);
    await Simulator.tick();

    expect(validator.identityValid.value, LogicValue.zero);
    expect(upstream.ready.value, LogicValue.one);
    expect(downstream.valid.value, LogicValue.zero);
    expect(validator.stale.value, LogicValue.one);
    expect(validator.invalidIndex.value, LogicValue.zero);

    upstream.data.tag.inject(7);
    await Simulator.tick();

    expect(validator.identityValid.value, LogicValue.zero);
    expect(upstream.ready.value, LogicValue.one);
    expect(validator.stale.value, LogicValue.zero);
    expect(validator.invalidIndex.value, LogicValue.one);
  });

  test('holds a current completion when downstream is stalled', () async {
    final upstream = ReadyAndValidInterface(
      GenerationalTag(tagWidth: 2, generationWidth: 1),
    );
    final liveGenerations = [
      Logic(),
      Logic(),
      Logic(),
      Logic(),
    ];
    final liveMask = Logic(width: 4);
    final downstream = ReadyAndValidInterface(
      GenerationalTag(tagWidth: 2, generationWidth: 1),
    );
    final validator = ReadyValidCompletionIdentityValidator(
      upstream: upstream,
      downstream: downstream,
      liveGenerations: liveGenerations,
      liveMask: liveMask,
      identityOf: (completion) => (
        index: completion.tag,
        generation: completion.generation,
      ),
    );
    await validator.build();

    upstream.valid.inject(1);
    upstream.data.tag.inject(2);
    upstream.data.generation.inject(1);
    liveMask.inject(4);
    liveGenerations[2].inject(1);
    downstream.ready.inject(0);
    await Simulator.tick();

    expect(validator.identityValid.value, LogicValue.one);
    expect(upstream.ready.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.one);
    expect(validator.accepted.value, LogicValue.zero);
    expect(validator.stale.value, LogicValue.zero);
  });

  test('rejects generation observations with the wrong width', () {
    final upstream = ReadyAndValidInterface(
      GenerationalTag(tagWidth: 2, generationWidth: 2),
    );
    final downstream = ReadyAndValidInterface(
      GenerationalTag(tagWidth: 2, generationWidth: 2),
    );
    expect(
      () => ReadyValidCompletionIdentityValidator(
        upstream: upstream,
        downstream: downstream,
        liveGenerations: [Logic(), Logic()],
        liveMask: Logic(width: 2),
        identityOf: (completion) => (
          index: completion.tag,
          generation: completion.generation,
        ),
      ),
      throwsArgumentError,
    );
  });
}
