// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// protected_partial_write_policy.dart
// Partial-write policy for protected memories.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

/// Policy for applying a partial write to protected memory.
/// {@category Memory}
enum ProtectedPartialWritePolicy {
  /// The memory is not protected, so no policy is selected.
  none,

  /// Each independently protected lane is written only when its mask is set.
  independentLanes,

  /// A partial write performs a read-modify-write before re-encoding.
  readModifyWrite
}
