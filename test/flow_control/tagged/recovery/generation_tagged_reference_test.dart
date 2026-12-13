// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// generation_tagged_reference_test.dart
// Tests for Generation Tagged Reference.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('accepts matching live generations and rejects stale references',
      () async {
    final reference =
        GenerationTaggedReference(indexWidth: 2, generationWidth: 2);
    final generations = [Logic(width: 2), Logic(width: 2), Logic(width: 2)];
    final liveMask = Logic(width: 3);
    final validator = GenerationTaggedReferenceValidator(
        reference: reference, liveGenerations: generations, liveMask: liveMask);
    await validator.build();
    unawaited(Simulator.run());

    generations[0].inject(1);
    generations[1].inject(2);
    generations[2].inject(3);
    liveMask.inject(0x7);
    reference.index.inject(1);
    reference.generation.inject(2);
    await Simulator.tick();
    expect(validator.valid.value, LogicValue.one);
    expect(validator.stale.value, LogicValue.zero);

    reference.generation.inject(1);
    await Simulator.tick();
    expect(validator.valid.value, LogicValue.zero);
    expect(validator.stale.value, LogicValue.one);

    reference.index.inject(3);
    await Simulator.tick();
    expect(validator.invalidIndex.value, LogicValue.one);
    expect(validator.stale.value, LogicValue.zero);
    await Simulator.endSimulation();
  });
}
