// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_counter.dart
// Single-clock, saturating counter for one credit pool.
//
// 2026 July 31
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Tracks available capacity for one credit-controlled sender.
///
/// `debit` consumes one credit when capacity is available. `creditReturn`
/// restores one credit. Simultaneous debit and return preserve the count
/// including at full capacity. Invalid debits or returns leave the count
/// unchanged and assert `underflow` or `overflow` for that cycle.
///
/// [sameCyclePolicy] defaults to conservative start-of-cycle eligibility.
/// Optional synchronous `clear` restores [initialCredits], while `load` and
/// `loadValue` support runtime provisioning. Clear has priority over load and
/// both suppress accounting events.
///
/// This unit-event API is implemented as a compatibility specialization of
/// [CountedCreditCounter], so both counters share one accounting mechanism.
/// {@category Flow Control}
class CreditCounter extends Module implements CreditPoolStatus {
  static String _definitionName(
      int maximumCredits,
      int initialCredits,
      int? criticalThreshold,
      CreditSameCyclePolicy sameCyclePolicy,
      Logic? clear,
      Logic? load,
      Logic? loadValue) {
    final sameCycleMode =
        sameCyclePolicy == CreditSameCyclePolicy.atomicNet ? 'A' : 'D';
    return 'CreditCounter_M$maximumCredits'
        '_I$initialCredits'
        '_T${criticalThreshold ?? 'N'}'
        '_$sameCycleMode'
        '_C${clear == null ? 0 : 1}'
        '_L${load == null ? 0 : loadValue?.width ?? 0}';
  }

  /// Maximum number of credits in the pool.
  @override
  final int maximumCredits;

  /// Credit count restored by reset.
  @override
  final int initialCredits;

  /// Optional balance at or below which [critical] is asserted.
  @override
  final int? criticalThreshold;

  /// Eligibility rule for simultaneous debit and return events.
  @override
  final CreditSameCyclePolicy sameCyclePolicy;

  /// Current number of available credits.
  @override
  Logic get count => output('count');

  /// High when the pool contains at least one credit.
  @override
  Logic get available => output('available');

  /// High when the current balance is at or below [criticalThreshold].
  ///
  /// This is low when no threshold was configured.
  @override
  Logic get critical => output('critical');

  /// High when `debit` targeted an empty pool.
  @override
  Logic get underflow => output('underflow');

  /// High when `creditReturn` targeted a full pool without a simultaneous
  /// debit.
  @override
  Logic get overflow => output('overflow');

  /// High when an asserted load requests more than [maximumCredits].
  @override
  Logic get loadOutOfRange => output('loadOutOfRange');

  /// Creates a single-pool credit counter.
  CreditCounter(
      {required Logic clk,
      required Logic reset,
      required Logic debit,
      required Logic creditReturn,
      required this.maximumCredits,
      required this.initialCredits,
      this.criticalThreshold,
      Logic? clear,
      Logic? load,
      Logic? loadValue,
      this.sameCyclePolicy = CreditSameCyclePolicy.debitThenReturn,
      super.name = 'credit_counter'})
      : super(
            definitionName: _definitionName(maximumCredits, initialCredits,
                criticalThreshold, sameCyclePolicy, clear, load, loadValue)) {
    if (maximumCredits < 1) {
      throw ArgumentError.value(
          maximumCredits, 'maximumCredits', 'Must be at least one.');
    }
    if (initialCredits < 0 || initialCredits > maximumCredits) {
      throw ArgumentError.value(
          initialCredits,
          'initialCredits'
          'Must be between zero and maximumCredits.');
    }
    final configuredCriticalThreshold = criticalThreshold;
    if (configuredCriticalThreshold != null &&
        (configuredCriticalThreshold < 0 ||
            configuredCriticalThreshold > maximumCredits)) {
      throw ArgumentError.value(criticalThreshold, 'criticalThreshold',
          'Must be between zero and maximumCredits.');
    }
    if ((load == null) != (loadValue == null)) {
      throw ArgumentError(
          'load and loadValue must either both be provided or both omitted.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localDebit = addInput('debit', debit);
    final localCreditReturn = addInput('creditReturn', creditReturn);
    final localClear = clear == null ? null : addInput('clear', clear);
    final localLoad = load == null ? null : addInput('load', load);
    final localLoadValue = loadValue == null
        ? null
        : addInput('loadValue', loadValue, width: loadValue.width);
    final implementation = CountedCreditCounter(
      clk: localClk,
      reset: localReset,
      clear: localClear,
      load: localLoad,
      loadValue: localLoadValue,
      debitCount: localDebit,
      creditReturnCount: localCreditReturn,
      maximumCredits: maximumCredits,
      initialCredits: initialCredits,
      criticalThreshold: criticalThreshold,
      sameCyclePolicy: sameCyclePolicy,
      name: '${name}_accounting',
    );

    addOutput('count', width: implementation.count.width) <=
        implementation.count;
    addOutput('available') <= implementation.available;
    addOutput('critical') <= implementation.critical;
    addOutput('underflow') <= implementation.underflow;
    addOutput('overflow') <= implementation.overflow;
    addOutput('loadOutOfRange') <= implementation.loadOutOfRange;
  }
}
