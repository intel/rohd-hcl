// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// counted_queue_banking_topology.dart
// Explicit conflict-free banking geometry for counted queues.
//
// 2026 September 8
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd_hcl/rohd_hcl.dart';

/// Physical banking geometry for a counted queue with one read and write port.
///
/// Every accepted operation accesses a circular window of consecutive logical
/// slots. This topology computes the worst per-bank access multiplicity across
/// every possible ring pointer, including logical wraparound. A compatible
/// topology requires at most one read and one write in every bank, enabling an
/// initiation interval of one without arbitration, replay, or serialization.
///
/// Ordinary modulo interleaving can conflict at logical wrap when [capacity] is
/// not divisible by [bankCount]. Call [requireCompatible] before constructing
/// hardware rather than assuming `bankCount >= laneCount` is sufficient.
/// {@category Memory}
class CountedQueueBankingTopology {
  /// Number of logical queue slots.
  final int capacity;

  /// Maximum number of lanes in one enqueue or dequeue operation.
  final int laneCount;

  /// Number of independently addressed physical banks.
  final int bankCount;

  /// Flat-slot mapping policy.
  final MemoryBankingPolicy policy;

  /// Compile-time flat-to-bank mapping.
  late final BankedMemoryLayout layout = BankedMemoryLayout(
    entryCount: capacity,
    bankCount: bankCount,
    policy: policy,
  );

  /// Maximum number of meaningful lanes in one operation.
  int get maximumTransferCount => min(capacity, laneCount);

  /// Independent combinational read ports provided by every bank.
  int get readPortsPerBank => 1;

  /// Independent edge-triggered write ports provided by every bank.
  int get writePortsPerBank => 1;

  /// Accepted-operation initiation interval when compatible.
  int get initiationInterval => 1;

  /// Stable identity suitable for parameterized module names.
  String get identity => '${policy.name}C${capacity}L${laneCount}B$bankCount'
      'R${readPortsPerBank}W$writePortsPerBank';

  /// Creates a counted-queue bank topology.
  CountedQueueBankingTopology({
    required this.capacity,
    required this.laneCount,
    required this.bankCount,
    this.policy = MemoryBankingPolicy.interleaved,
  }) {
    if (capacity < 1 || laneCount < 1) {
      throw ArgumentError('Capacity and lane count must be positive.');
    }
    if (bankCount < 1 || bankCount > capacity) {
      throw ArgumentError(
          'Bank count must be positive and at most the queue capacity.');
    }
  }

  /// Worst number of simultaneous accesses to any one bank.
  int get requiredPortsPerBank {
    var requiredPorts = 0;
    for (var base = 0; base < capacity; base++) {
      final accesses = List.filled(bankCount, 0);
      for (var lane = 0; lane < maximumTransferCount; lane++) {
        final slot = (base + lane) % capacity;
        accesses[layout.coordinateOf(slot).bank]++;
      }
      requiredPorts = max(requiredPorts, accesses.reduce(max));
    }
    return requiredPorts;
  }

  /// Whether every full-width circular window is conflict-free.
  bool get isCompatible =>
      requiredPortsPerBank <= readPortsPerBank &&
      requiredPortsPerBank <= writePortsPerBank;

  /// Human-readable incompatibility, or `null` when conflict-free.
  String? get incompatibilityReason => isCompatible
      ? null
      : 'requires $requiredPortsPerBank accesses to one bank for some '
          '$maximumTransferCount-lane circular window, but each bank provides '
          '$readPortsPerBank read and $writePortsPerBank write port.';

  /// Throws when this topology would require arbitration or serialization.
  void requireCompatible() {
    final reason = incompatibilityReason;
    if (reason != null) {
      throw ArgumentError('Counted queue topology $identity $reason');
    }
  }
}
