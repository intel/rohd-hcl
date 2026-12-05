// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// mask_round_robin_arbiter_model.dart
// Software model of MaskRoundRobinArbiter.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

/// A software model of a `MaskRoundRobinArbiter`.
///
/// After granting requester `i`, requesters above `i` have priority. If none
/// of them is requesting, the lowest requester wins without changing the mask.
class MaskRoundRobinArbiterModel {
  /// Number of requesters.
  final int count;

  int _maskStart = 0;

  /// Creates an arbiter model for [count] requesters.
  MaskRoundRobinArbiterModel(this.count);

  /// The granted requester, or `null` if nothing requests.
  int? select(bool Function(int requester) requesting) {
    for (var i = _maskStart; i < count; i++) {
      if (requesting(i)) {
        return i;
      }
    }
    for (var i = 0; i < _maskStart && i < count; i++) {
      if (requesting(i)) {
        return i;
      }
    }
    return null;
  }

  /// Updates the mask after a clock edge with [grant].
  void commit(int? grant) {
    if (grant != null) {
      _maskStart = grant + 1;
    }
  }

  /// Restores the all-requesters mask.
  void reset() => _maskStart = 0;
}
