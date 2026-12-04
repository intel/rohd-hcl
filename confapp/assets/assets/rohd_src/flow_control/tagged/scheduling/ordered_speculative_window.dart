// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ordered_speculative_window.dart
// Ordered retirement and recovery policy contract.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Ordered head-retirement and suffix-recovery policy for speculative slots.
///
/// This facet is intentionally separate from [SpeculativeIndexedWindow].
/// Implementations may retain complete entries inline, as
/// [ReadyValidRewindableOrderWindow] does, or pair the order tokens with
/// indirect metadata stored in another indexed unit.
/// {@category Flow Control}
abstract interface class OrderedSpeculativeWindow<LogicType extends Logic>
    implements StateTransactionCapabilityProvider {
  /// Number of retained entries.
  int get capacity;

  /// Number of enqueue and head-view lanes.
  int get laneCount;

  /// Width of physical ring indices.
  int get indexWidth;

  /// Width of wrapping sequence identities.
  int get sequenceWidth;

  /// Dense program-order enqueue bundle.
  ReadyValidInterface<CompactedLanes<LogicType>> get enqueue;

  /// Transaction requesting removal of oldest entries.
  ReadyValidInterface<Logic> get retire;

  /// Transaction restoring a previously exposed tail checkpoint.
  ReadyValidInterface<OrderedTag> get rewind;

  /// Oldest retained entries, dense from lane zero.
  CompactedLanes<LogicType> get headWindow;

  /// Current insertion boundary.
  OrderedTag get tailCheckpoint;

  /// Proposed insertion boundary after every enqueue-lane prefix.
  List<OrderedTag> get tailCheckpointsAfterLanePrefixes;

  /// Number of currently retained entries.
  Logic get occupancy;

  /// Number of unused entries.
  Logic get availableCount;

  /// High when no entry is retained.
  Logic get empty;

  /// High when every entry is retained.
  Logic get full;

  /// High for an accepted zero or oversized enqueue count.
  Logic get invalidEnqueueCount;

  /// High for an accepted zero or oversized retirement count.
  Logic get invalidRetireCount;

  /// High when an accepted rewind is outside the live tail interval.
  Logic get invalidRewind;
}
