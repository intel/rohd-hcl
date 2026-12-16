// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_pool_status.dart
// Common observability for available-slot credit accounting.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/credit/accounting/credit_same_cycle_policy.dart';

/// Common status exposed by bounded available-slot credit ledgers.
///
/// Implementations may accept fixed unit events or counted events, but every
/// implementation reports the same bounded balance and violation status.
abstract interface class CreditPoolStatus {
  /// Maximum representable and legal available-credit balance.
  int get maximumCredits;

  /// Balance installed by reset.
  int get initialCredits;

  /// Optional inclusive low-water threshold.
  int? get criticalThreshold;

  /// Ordering used when debit and return events occur together.
  CreditSameCyclePolicy get sameCyclePolicy;

  /// Current available-credit balance.
  Logic get count;

  /// High when at least one credit is available.
  Logic get available;

  /// High when [count] is at or below [criticalThreshold].
  Logic get critical;

  /// High when the requested debit cannot be accepted.
  Logic get underflow;

  /// High when the requested return cannot be accepted.
  Logic get overflow;

  /// High when a requested runtime load exceeds [maximumCredits].
  Logic get loadOutOfRange;
}
