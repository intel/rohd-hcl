// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_admission_calculation.dart
// Shared combinational credit-admission calculation.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/credit/accounting/credit_same_cycle_policy.dart';

/// Determines whether [requirement] can be met by a credit pool.
///
/// With [CreditSameCyclePolicy.debitThenReturn], only [currentCredits]
/// establishes admission. With [CreditSameCyclePolicy.atomicNet],
/// [returnsThisCycle] is available only when the complete prospective debit
/// and return update fits within zero and [maximumCredits]. The atomic checks
/// match the reject-policy boundary predicates in `CountedCreditCounter`, so
/// admission cannot authorize an update that accounting would reject.
Logic creditRequirementIsMet({
  required Logic currentCredits,
  required Logic requirement,
  required Logic returnsThisCycle,
  required int maximumCredits,
  required CreditSameCyclePolicy sameCyclePolicy,
  required String name,
}) {
  if (maximumCredits < 1) {
    throw ArgumentError.value(
      maximumCredits,
      'maximumCredits',
      'Must be at least one.',
    );
  }
  if (currentCredits.width < 1 ||
      requirement.width < 1 ||
      returnsThisCycle.width < 1) {
    throw ArgumentError('Credit-admission signals must not be empty.');
  }

  final calculationWidth = max(
        maximumCredits.bitLength,
        max(
          currentCredits.width,
          max(requirement.width, returnsThisCycle.width),
        ),
      ) +
      1;
  final current =
      currentCredits.zeroExtend(calculationWidth).named('${name}_current');
  final requestedDebits =
      requirement.zeroExtend(calculationWidth).named('${name}_debits');
  if (sameCyclePolicy == CreditSameCyclePolicy.debitThenReturn) {
    return (~current.lt(requestedDebits)).named(name);
  }

  final requestedReturns =
      returnsThisCycle.zeroExtend(calculationWidth).named('${name}_returns');
  final maximum = Const(maximumCredits, width: calculationWidth);
  final debitExceedsPool =
      maximum.lt(requestedDebits).named('${name}_debit_exceeds_pool');
  final returnExceedsPool =
      maximum.lt(requestedReturns).named('${name}_return_exceeds_pool');
  final availableWithReturns = (current + requestedReturns).named(
    '${name}_available_with_returns',
  );
  final debitExceedsAvailable =
      (debitExceedsPool | availableWithReturns.lt(requestedDebits)).named(
    '${name}_debit_exceeds_available',
  );
  final availableLimitWithDebits = (maximum + requestedDebits).named(
    '${name}_available_limit_with_debits',
  );
  final returnsExceedRoom =
      (returnExceedsPool | availableLimitWithDebits.lt(availableWithReturns))
          .named('${name}_returns_exceed_room');

  return (~(debitExceedsAvailable | returnsExceedRoom)).named(name);
}
