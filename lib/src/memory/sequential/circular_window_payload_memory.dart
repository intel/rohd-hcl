// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// circular_window_payload_memory.dart
// Ring-indexed payload storage for ordered speculative windows.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Banked payload storage addressed by a wrapping circular-window index.
///
/// The storage contract is deliberately independent from retirement and
/// recovery policy. Callers own the head/tail state and use the helpers here
/// to map ring indices into the bounded payload store. The ring index width is
/// the ports' address width, and stored payloads preserve the ports' schema.
class CircularWindowPayloadMemory<LogicType extends Logic>
    extends BankedSynchronousMemory<LogicType> {
  /// Number of payload slots in the circular window.
  final int capacity;

  /// Width of the logical ring index.
  int get indexWidth => addrWidth;

  /// Creates circular-window payload storage.
  CircularWindowPayloadMemory(
    super.clk,
    super.reset,
    super.writePorts,
    super.readPorts, {
    required this.capacity,
    required super.bankCount,
    super.bankConflictPolicy = SynchronousMemoryBankConflictPolicy.disallow,
    super.bankMapping = SynchronousMemoryBankMapping.lowAddressBits,
    super.readUnderWrite = SynchronousRamReadUnderWrite.readFirst,
    super.memoryFunctor,
    super.multiPortMemoryFunctor,
    super.readLatency = 1,
    super.name = 'circular_window_payload_memory',
  }) : super(
          entryCount: capacity,
        ) {
    if (capacity < 1 || (BigInt.one << indexWidth) < BigInt.from(capacity)) {
      throw ArgumentError(
        'Capacity must be positive, and the port address width must '
        'represent the full capacity.',
      );
    }
  }

  /// Returns the ring index after [steps] forward positions.
  int advanceIndex(int index, int steps) => _normalize(index + steps, capacity);

  /// Returns the ring index after [steps] backward positions.
  int retreatIndex(int index, int steps) => _normalize(index - steps, capacity);

  /// Returns forward distance from [from] to [to] in the ring.
  int distance(int from, int to) => _normalize(to - from, capacity);

  static int _normalize(int value, int modulus) {
    final result = value % modulus;
    return result < 0 ? result + modulus : result;
  }
}
