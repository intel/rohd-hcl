// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// index_allocator.dart
// Common ready/valid free-index allocation contract.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/memory/allocation/tag_release.dart';

/// Common contract implemented by ready/valid free-index allocators.
///
/// Implementations may use a flop bitmap, linked list, or prefetched memory
/// ring. Allocation order and initialization latency remain implementation
/// contracts rather than properties of this interface. Whether a release can
/// be selected for allocation in the same cycle is also implementation policy.
/// {@category Memory}
abstract interface class ReadyValidIndexAllocator {
  /// Number of independently managed indices.
  int get capacity;

  /// Width required to represent every managed index.
  int get indexWidth;

  /// Irrevocable stream offering currently free indices.
  IrrevocableReadyValidInterface<Logic> get allocation;

  /// Stream returning previously allocated indices.
  ReadyValidInterface<TagRelease> get release;

  /// Number of indices currently available for allocation.
  Logic get availableCount;

  /// High when initialization is complete and no index is available.
  Logic get exhausted;
}

/// Protocol-neutral action contract of a free-index allocator core.
///
/// A client offers to take [allocatedIndex] with `allocate` while
/// [canAllocate] is high; [allocateAccepted] reports that it was taken. The
/// offered index stays stable until it is taken. A client offers to return an
/// index with `release`; [releaseAccepted] reports that it was accepted, which
/// requires [canRelease]. [canRelease] may depend on a same-cycle accepted
/// allocation. A ready/valid [ReadyValidIndexAllocator] shell maps its allocation and
/// release streams directly onto these actions.
/// {@category Memory}
abstract interface class IndexAllocator {
  /// Number of independently managed indices.
  int get capacity;

  /// Width required to represent every managed index.
  int get indexWidth;

  /// High when [allocatedIndex] is available to be taken.
  Logic get canAllocate;

  /// The index offered for allocation.
  Logic get allocatedIndex;

  /// High when an allocation offer is accepted this cycle.
  Logic get allocateAccepted;

  /// High when a returned index can be accepted this cycle.
  Logic get canRelease;

  /// High when a release offer is accepted this cycle.
  Logic get releaseAccepted;

  /// Number of indices currently available for allocation.
  Logic get availableCount;

  /// High while reset-time initialization is running.
  Logic get initializing;

  /// High when initialization is complete and no index is available.
  Logic get exhausted;
}
