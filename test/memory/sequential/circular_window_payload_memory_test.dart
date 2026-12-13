// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// circular_window_payload_memory_test.dart
// Tests circular-window payload storage.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('maps circular indices with bounded wraparound', () {
    final memory = CircularWindowPayloadMemory(
      Logic(),
      Logic(),
      [DataPortInterface(8, 3)],
      [SynchronousReadDataPortInterface(8, 3)],
      capacity: 5,
      bankCount: 1,
      multiPortMemoryFunctor: multiPortSynchronousMemoryFunctor,
    );

    expect(memory.advanceIndex(4, 1), 0);
    expect(memory.advanceIndex(3, 7), 0);
    expect(memory.retreatIndex(0, 1), 4);
    expect(memory.distance(4, 1), 2);
  });

  test('rejects ports whose index width cannot address the window', () {
    expect(
      () => CircularWindowPayloadMemory(
        Logic(),
        Logic(),
        [DataPortInterface(8, 2)],
        <SynchronousReadDataPortInterface>[],
        capacity: 5,
        bankCount: 1,
        multiPortMemoryFunctor: multiPortSynchronousMemoryFunctor,
      ),
      throwsArgumentError,
    );
  });

  test('builds generalized banked payload storage', () async {
    final memory = CircularWindowPayloadMemory(
      Logic(),
      Logic(),
      [
        MaskedDataPortInterface(16, 3),
        DataPortInterface(16, 3),
      ],
      [
        SynchronousReadDataPortInterface(16, 3),
        SynchronousReadDataPortInterface(16, 3),
      ],
      capacity: 8,
      bankCount: 2,
      bankConflictPolicy: SynchronousMemoryBankConflictPolicy.lowestPortWins,
      multiPortMemoryFunctor: multiPortSynchronousMemoryFunctor,
    );
    await memory.build();

    expect(memory.dumpSystemVerilog(), contains('MultiPortSynchronousMemory'));
    expect(memory.admissionGrants, hasLength(4));
  });
}
