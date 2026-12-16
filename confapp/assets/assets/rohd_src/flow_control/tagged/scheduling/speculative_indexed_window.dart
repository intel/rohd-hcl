// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// speculative_indexed_window.dart
// General indexed speculative ownership contract.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// General indexed ownership and lifecycle contract for speculative units.
///
/// The payload may be the complete operation metadata (inline storage), or a
/// slot/index into another unit (indirect storage). This contract intentionally
/// does not impose issue ordering, retirement ordering, or payload ownership
/// beyond the indexed lookup behavior.
///
/// Active lists, reservation stations, load/store queues, and replay buffers
/// can share this contract while composing different selection and retirement
/// policies around it.
/// {@category Flow Control}
abstract interface class SpeculativeIndexedWindow<LogicType extends Logic>
    implements StateTransactionCapabilityProvider {
  /// Number of directly indexed speculative slots.
  int get capacity;

  /// Width required to identify every slot.
  int get tagWidth;

  /// Number of ordered allocation lanes.
  int get allocationLaneCount;

  /// Number of combinational lookup ports.
  int get lookupCount;

  /// Ordered slot-allocation streams.
  List<ReadyValidInterface<Tagged<LogicType>>> get allocations;

  /// Transaction quarantining selected live slots.
  ReadyValidInterface<Logic> get cancellationMask;

  /// Transaction releasing selected slots.
  ReadyValidInterface<Logic> get releaseMask;

  /// Payload retained for each indexed slot.
  List<LogicType> get entryData;

  /// Payload selected by each lookup tag.
  List<LogicType> get lookupData;

  /// One live bit per indexed slot.
  Logic get liveTags;

  /// One canceled bit per indexed slot.
  Logic get canceledTags;

  /// Live state after accepted release, allocation, and cancellation inputs.
  Logic get liveTagsAfterUpdates;

  /// Canceled state after accepted updates.
  Logic get canceledTagsAfterUpdates;

  /// One live result per lookup port.
  Logic get lookupLive;

  /// One canceled result per lookup port.
  Logic get lookupCanceled;

  /// Number of live slots, including quarantined slots.
  Logic get liveCount;

  /// High when no slot is live.
  Logic get empty;

  /// High when every slot is live.
  Logic get full;

  /// One bit per accepted allocation outside the slot domain.
  Logic get invalidAllocations;

  /// One bit per accepted allocation replacing live state.
  Logic get duplicateAllocations;

  /// Requested cancellation bits without an updated live slot.
  Logic get cancelUnallocatedMask;

  /// Requested cancellation bits for an already canceled slot.
  Logic get duplicateCancelMask;

  /// Requested release bits without a live slot.
  Logic get doubleReleaseMask;

  /// One bit per lookup outside the slot domain.
  Logic get invalidLookups;
}
