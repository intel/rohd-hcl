// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// packed_lane_order.dart
// Physical element ordering for packed vectors.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

/// Selects the physical ordering of lanes within a packed vector.
enum PackedLaneOrder {
  /// Lane zero occupies the least-significant element-width bits.
  leastSignificantFirst,

  /// Lane zero occupies the most-significant element-width bits.
  mostSignificantFirst,
}
