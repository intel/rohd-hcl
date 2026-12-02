// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// counted_queue_banking_topology_test.dart
// Tests counted wide-queue banking geometry.
//
// 2026 September 8
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('accepts conflict-free divisible interleaved geometry', () {
    final topology = CountedQueueBankingTopology(
      capacity: 6,
      laneCount: 3,
      bankCount: 3,
    );

    expect(topology.requiredPortsPerBank, 1);
    expect(topology.isCompatible, isTrue);
    expect(topology.identity, 'interleavedC6L3B3R1W1');
    expect(topology.requireCompatible, returnsNormally);
  });

  test('rejects an interleaved circular-wrap bank conflict', () {
    final topology = CountedQueueBankingTopology(
      capacity: 5,
      laneCount: 3,
      bankCount: 3,
    );

    expect(topology.requiredPortsPerBank, 2);
    expect(topology.isCompatible, isFalse);
    expect(topology.incompatibilityReason, contains('requires 2 accesses'));
    expect(topology.requireCompatible, throwsArgumentError);
  });

  test('accepts exact-capacity banking for a non-divisible queue', () {
    final topology = CountedQueueBankingTopology(
      capacity: 5,
      laneCount: 3,
      bankCount: 5,
    );

    expect(topology.requiredPortsPerBank, 1);
    expect(topology.isCompatible, isTrue);
  });

  test('reports actual contiguous-layout multiplicity', () {
    final topology = CountedQueueBankingTopology(
      capacity: 6,
      laneCount: 3,
      bankCount: 3,
      policy: MemoryBankingPolicy.contiguous,
    );

    expect(topology.requiredPortsPerBank, 2);
    expect(topology.isCompatible, isFalse);
  });

  test('rejects invalid bank geometry', () {
    expect(
      () => CountedQueueBankingTopology(
        capacity: 2,
        laneCount: 2,
        bankCount: 3,
      ),
      throwsArgumentError,
    );
  });
}
