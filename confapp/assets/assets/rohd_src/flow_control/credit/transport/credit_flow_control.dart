// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_flow_control.dart
// Provides shared credit transfer and return event views.
//
// 2026
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

/// A payload-independent view of unit-credit flow control.
///
/// Each asserted [valid] consumes one credit selected by [pool].
/// [creditReturn] contains one independently returned credit bit per pool.
/// The view adds no ports, storage, provisioning, or same-cycle eligibility
/// policy. Protocol-specific interfaces can expose it without changing their
/// wire names, payload layout, or endpoint directions.
/// {@category Flow Control}
class CreditFlowControl {
  /// Indicates a transfer, not an offer awaiting a ready signal.
  final Logic valid;

  /// Accounting pool consumed by a transfer, or null for a single pool.
  final Logic? pool;

  /// One returned-credit bit per independent accounting pool.
  final Logic creditReturn;

  /// Number of independently accounted credit pools.
  int get poolCount => creditReturn.width;

  late final List<Logic> _selected = [
    for (var index = 0; index < poolCount; index++) pool?.eq(index) ?? Const(1),
  ];

  /// One-hot debit events suitable for credit counters and VF checkers.
  late final Logic debit =
      [for (final selected in _selected) valid & selected].rconcat();

  /// A transfer whose selector does not identify a configured pool.
  ///
  /// Consumers must check this in addition to debit/return conservation.
  late final Logic invalidPool = valid & ~_selected.rconcat().or();

  /// Views existing credit-control signals.
  CreditFlowControl({
    required this.valid,
    required this.creditReturn,
    this.pool,
  }) {
    if (valid.width != 1 ||
        poolCount < 1 ||
        (poolCount > 1 && pool == null) ||
        (pool != null && pool!.width < poolCount.log2Ceil)) {
      throw ArgumentError(
          'Credit flow requires a one-bit valid and a selector wide enough '
          'for every returned-credit pool.');
    }
  }
}
