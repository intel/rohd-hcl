// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_same_cycle_policy.dart
// Same-cycle debit and return accounting policies.
//
// 2026 August 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

/// Determines how same-cycle credit debits and returns establish eligibility.
enum CreditSameCyclePolicy {
  /// Debits use the balance at the start of the cycle. Accepted returns are
  /// applied afterward and cannot authorize an otherwise invalid debit.
  debitThenReturn,

  /// Debits and returns form one atomic net update. A same-cycle return may
  /// authorize a debit, and a same-cycle debit may create room for a return.
  atomicNet,
}
