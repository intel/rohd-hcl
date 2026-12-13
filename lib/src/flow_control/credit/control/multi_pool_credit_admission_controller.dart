// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_pool_credit_admission_controller.dart
// Protocol-neutral atomic admission across multiple credit pools.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/credit/accounting/counted_credit_counter.dart';
import 'package:rohd_hcl/src/flow_control/credit/accounting/credit_same_cycle_policy.dart';
import 'package:rohd_hcl/src/flow_control/credit/control/credit_admission_calculation.dart';

String _criticalThresholdName(List<int>? thresholds) =>
    thresholds == null ? 'N' : thresholds.join('x');

String _sameCyclePolicyName(CreditSameCyclePolicy policy) =>
    policy == CreditSameCyclePolicy.atomicNet ? 'A' : 'D';

/// Atomically admits and accounts for requirements across multiple pools.
///
/// [requirements] and [creditReturnCounts] provide one explicit action count
/// per pool. When [commit] is asserted, all requirements are committed only if
/// [canCommit] is high. A denied commit debits no pool, preventing partial
/// reservation. The controller contains no transport interfaces and can be
/// composed beneath ready/valid or other protocol adapters.
///
/// [sameCyclePolicy] determines whether a return can fund a same-cycle commit.
/// Returns and committed debits are accounted by one [CountedCreditCounter]
/// per pool. Each counter rejects boundary-crossing counts.
///
/// {@category Flow Control}
class MultiPoolCreditAdmissionController extends Module {
  /// Maximum balance for each independently accounted pool.
  final List<int> maximumCredits;

  /// Balance restored by reset for each pool.
  final List<int> initialCredits;

  /// Optional low-water threshold for each pool.
  final List<int>? criticalThresholds;

  /// Same-cycle eligibility rule used by every pool counter.
  final CreditSameCyclePolicy sameCyclePolicy;

  /// Number of independently accounted pools.
  int get poolCount => maximumCredits.length;

  /// Requirement inputs in pool order.
  late final List<Logic> requirements;

  /// Commit-action request for the current requirements.
  late final Logic commit;

  /// Counted return-action inputs in pool order.
  late final List<Logic> creditReturnCounts;

  /// High when every pool can satisfy its current requirement.
  Logic get canCommit => output('canCommit');

  /// High when [commit] is accepted atomically by every pool.
  Logic get committed => output('committed');

  /// Counts debited by the current committed action, otherwise zero.
  late final LogicArray debitCounts;

  /// Current balances in pool order.
  late final LogicArray credits;

  /// Low-water indication for each pool.
  late final LogicArray critical;

  /// One accounting-underflow diagnostic bit per pool.
  late final LogicArray underflow;

  /// One accounting-overflow diagnostic bit per pool.
  late final LogicArray overflow;

  /// Creates an atomic protocol-neutral multi-pool admission controller.
  MultiPoolCreditAdmissionController({
    required Logic clk,
    required Logic reset,
    required List<Logic> requirements,
    required Logic commit,
    required List<Logic> creditReturnCounts,
    required List<int> maximumCredits,
    required List<int> initialCredits,
    List<int>? criticalThresholds,
    this.sameCyclePolicy = CreditSameCyclePolicy.debitThenReturn,
    super.name = 'multi_pool_credit_admission_controller',
  })  : maximumCredits = List.unmodifiable(maximumCredits),
        initialCredits = List.unmodifiable(initialCredits),
        criticalThresholds = criticalThresholds == null
            ? null
            : List.unmodifiable(criticalThresholds),
        super(
          definitionName: 'MultiPoolCreditAdmissionController_P'
              '${maximumCredits.length}_M${maximumCredits.join('x')}'
              '_I${initialCredits.join('x')}'
              '_T${_criticalThresholdName(criticalThresholds)}'
              '_D${requirements.map((signal) => signal.width).join('x')}'
              '_R${creditReturnCounts.map((signal) => signal.width).join('x')}'
              '_${_sameCyclePolicyName(sameCyclePolicy)}',
        ) {
    if (this.maximumCredits.isEmpty ||
        this.maximumCredits.length != this.initialCredits.length) {
      throw ArgumentError(
        'maximumCredits and initialCredits must have equal non-zero length.',
      );
    }
    if (requirements.length != poolCount ||
        requirements.any((requirement) => requirement.width < 1)) {
      throw ArgumentError(
        'requirements must contain one non-empty count per credit pool.',
      );
    }
    if (creditReturnCounts.length != poolCount ||
        creditReturnCounts.any((count) => count.width < 1)) {
      throw ArgumentError(
        'creditReturnCounts must contain one non-empty count per credit pool.',
      );
    }
    if (commit.width != 1) {
      throw ArgumentError.value(commit.width, 'commit.width', 'Must be one.');
    }
    if (this.criticalThresholds != null &&
        this.criticalThresholds!.length != poolCount) {
      throw ArgumentError(
        'criticalThresholds must have one entry per credit pool.',
      );
    }
    for (var pool = 0; pool < poolCount; pool++) {
      if (this.maximumCredits[pool] < 1) {
        throw ArgumentError.value(
          this.maximumCredits[pool],
          'maximumCredits[$pool]',
          'Must be at least one.',
        );
      }
      if (this.initialCredits[pool] < 0 ||
          this.initialCredits[pool] > this.maximumCredits[pool]) {
        throw ArgumentError.value(
          this.initialCredits[pool],
          'initialCredits[$pool]',
          'Must fit the corresponding pool.',
        );
      }
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.requirements = List<Logic>.generate(
      poolCount,
      (pool) => addInput(
        'requirement_$pool',
        requirements[pool],
        width: requirements[pool].width,
      ),
    );
    this.commit = addInput('commit', commit);
    this.creditReturnCounts = List<Logic>.generate(
      poolCount,
      (pool) => addInput(
        'creditReturnCount_$pool',
        creditReturnCounts[pool],
        width: creditReturnCounts[pool].width,
      ),
    );

    final requirementWidth =
        this.requirements.map((requirement) => requirement.width).reduce(max);
    final balanceWidth = max(
      1,
      this.maximumCredits.map((maximum) => maximum.bitLength).reduce(max),
    );
    debitCounts = addOutputArray(
      'debitCounts',
      dimensions: [poolCount],
      elementWidth: requirementWidth,
    );
    credits = addOutputArray(
      'credits',
      dimensions: [poolCount],
      elementWidth: balanceWidth,
    );
    critical = addOutputArray('critical', dimensions: [poolCount]);
    underflow = addOutputArray(
      'underflow',
      dimensions: [poolCount],
    );
    overflow = addOutputArray('overflow', dimensions: [poolCount]);
    addOutput('canCommit');
    addOutput('committed');

    final debitSignals = List<Logic>.generate(
      poolCount,
      (pool) => Logic(
        name: '${name}_debit_count_$pool',
        width: this.requirements[pool].width,
      ),
    );
    final poolHasCredits = <Logic>[];
    for (var pool = 0; pool < poolCount; pool++) {
      final counter = CountedCreditCounter(
        clk: localClk,
        reset: localReset,
        debitCount: debitSignals[pool],
        creditReturnCount: this.creditReturnCounts[pool],
        maximumCredits: this.maximumCredits[pool],
        initialCredits: this.initialCredits[pool],
        criticalThreshold: this.criticalThresholds?[pool],
        sameCyclePolicy: sameCyclePolicy,
        name: '${name}_pool_$pool',
      );
      poolHasCredits.add(
        creditRequirementIsMet(
          currentCredits: counter.count,
          requirement: this.requirements[pool],
          returnsThisCycle: this.creditReturnCounts[pool],
          maximumCredits: this.maximumCredits[pool],
          sameCyclePolicy: sameCyclePolicy,
          name: '${name}_has_credits_$pool',
        ),
      );
      debitCounts.elements[pool] <=
          debitSignals[pool].zeroExtend(requirementWidth);
      credits.elements[pool] <= counter.count.zeroExtend(balanceWidth);
      critical.elements[pool] <= counter.critical;
      underflow.elements[pool] <= counter.underflow;
      overflow.elements[pool] <= counter.overflow;
    }

    final allPoolsHaveCredits = poolHasCredits.rconcat().and().named(
          '${name}_can_commit',
        );
    final acceptedCommit = (this.commit & allPoolsHaveCredits).named(
      '${name}_committed',
    );
    canCommit <= allPoolsHaveCredits;
    committed <= acceptedCommit;
    for (var pool = 0; pool < poolCount; pool++) {
      debitSignals[pool] <=
          mux(
            acceptedCommit,
            this.requirements[pool],
            Const(0, width: this.requirements[pool].width),
          );
    }
  }
}
