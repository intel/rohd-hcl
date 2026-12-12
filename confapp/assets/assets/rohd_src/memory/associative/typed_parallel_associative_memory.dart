// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// typed_parallel_associative_memory.dart
// Public generic parallel-flop associative memory.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/memory/associative/parallel_associative_memory.dart'
    as implementation;

/// A synthesizable associative memory using parallel flop storage and
/// matching, preserving the declared key schema.
///
/// Keys are matched with the schema of the first port declaring [KeyType];
/// packed ports are explicit bridges. The indexed side-read key
/// output preserves the schema; use `typedSideReadResponses(keySchema)` for
/// typed side-read views.
/// {@category Memory}
class ParallelAssociativeMemory<KeyType extends Logic>
    extends implementation.ParallelAssociativeMemoryImplementation<KeyType> {
  /// Creates a parallel-flop associative memory storing typed keys.
  ParallelAssociativeMemory({
    required super.clk,
    required super.reset,
    required super.updatePorts,
    required super.lookupPorts,
    required super.entryCount,
    required super.contract,
    super.enableValidTracking,
    super.sideReadRequest,
    super.sideReadRequests,
    super.name,
  });
}
