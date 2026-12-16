// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// counted_credit_counter.dart
// Counted credit accounting with configurable same-cycle policy.
//
// 2026 August 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

String _countedCreditPolicySuffix(CountedCreditViolationPolicy policy) =>
    policy == CountedCreditViolationPolicy.saturate ? 'S' : 'R';

String _sameCyclePolicySuffix(CreditSameCyclePolicy policy) =>
    policy == CreditSameCyclePolicy.atomicNet ? 'A' : 'D';

int _returnCountWidth(Logic? creditReturnCount,
        ReadyValidInterface<CreditReturnEvent>? countedReturns) =>
    creditReturnCount?.width ?? countedReturns?.data.countWidth ?? 0;

/// Handling policy for counted credit requests that cross a pool boundary.
enum CountedCreditViolationPolicy {
  /// Reject the complete debit or return count for the violating side.
  reject,

  /// Apply as many debits or returns as the current pool state permits.
  saturate
}

/// Tracks a credit pool with counted debit and return events.
///
/// [sameCyclePolicy] determines whether returns can authorize same-cycle
/// debits. The default [CreditSameCyclePolicy.debitThenReturn] preserves
/// conservative start-of-cycle eligibility. [CreditSameCyclePolicy.atomicNet]
/// treats both counts as one atomic balance update.
///
/// [underflow] and [overflow] report requested counts that cross the pool
/// bounds. [violationPolicy] independently controls how much of each violating
/// side is accepted for debit-then-return accounting. Atomic reject policy
/// rejects both sides together when their combined update violates a bound.
///
/// Optional synchronous `clear` restores [initialCredits]. Optional `load`
/// installs `loadValue`, clamped to [maximumCredits] when out of range. Clear
/// has priority over load, and both have priority over debit and return events.
/// {@category Flow Control}
class CountedCreditCounter extends Module implements CreditPoolStatus {
  /// Maximum number of credits in the pool.
  @override
  final int maximumCredits;

  /// Credit count restored by reset.
  @override
  final int initialCredits;

  /// Optional balance at or below which [critical] is asserted.
  @override
  final int? criticalThreshold;

  /// Boundary handling for oversized debit or return requests.
  final CountedCreditViolationPolicy violationPolicy;

  /// Eligibility rule for concurrent debit and return requests.
  @override
  final CreditSameCyclePolicy sameCyclePolicy;

  /// Optional ready/valid counted-return input.
  late final ReadyValidInterface<CreditReturnEvent>? countedReturns;

  /// Current number of available credits.
  @override
  Logic get count => output('count');

  /// Number of requested debits applied on the next active clock edge.
  Logic get acceptedDebitCount => output('acceptedDebitCount');

  /// Number of requested returns applied on the next active clock edge.
  Logic get acceptedReturnCount => output('acceptedReturnCount');

  /// High when at least one credit is available.
  @override
  Logic get available => output('available');

  /// High when no credits are available.
  Logic get empty => output('empty');

  /// High when every configured credit is available.
  Logic get full => output('full');

  /// High when the current balance is at or below [criticalThreshold].
  ///
  /// This is low when no threshold was configured.
  @override
  Logic get critical => output('critical');

  /// High when the requested debit count exceeds current availability.
  @override
  Logic get underflow => output('underflow');

  /// High when requested returns exceed room after accepted debits.
  @override
  Logic get overflow => output('overflow');

  /// High when an asserted load requests more than [maximumCredits].
  @override
  Logic get loadOutOfRange => output('loadOutOfRange');

  /// Creates a counted credit pool.
  CountedCreditCounter(
      {required Logic clk,
      required Logic reset,
      required Logic debitCount,
      required this.maximumCredits,
      required this.initialCredits,
      this.criticalThreshold,
      Logic? creditReturnCount,
      ReadyValidInterface<CreditReturnEvent>? countedReturns,
      Logic? clear,
      Logic? load,
      Logic? loadValue,
      this.violationPolicy = CountedCreditViolationPolicy.reject,
      this.sameCyclePolicy = CreditSameCyclePolicy.debitThenReturn,
      super.name = 'counted_credit_counter'})
      : super(
            definitionName: 'CountedCreditCounter_M$maximumCredits'
                '_I${initialCredits}_D${debitCount.width}'
                '_R${_returnCountWidth(creditReturnCount, countedReturns)}_'
                '${_countedCreditPolicySuffix(violationPolicy)}'
                '${_sameCyclePolicySuffix(sameCyclePolicy)}'
                '_T${criticalThreshold ?? 'N'}'
                '_C${clear == null ? 0 : 1}'
                '_L${load == null ? 0 : loadValue?.width ?? 0}'
                '_E${countedReturns == null ? 0 : 1}') {
    if (maximumCredits < 1) {
      throw ArgumentError.value(
          maximumCredits, 'maximumCredits', 'Must be at least one.');
    }
    if (initialCredits < 0 || initialCredits > maximumCredits) {
      throw ArgumentError.value(initialCredits, 'initialCredits',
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
    if ((creditReturnCount == null) == (countedReturns == null)) {
      throw ArgumentError('Provide exactly one of creditReturnCount or '
          'countedReturns.');
    }
    if (countedReturns != null && countedReturns.data.poolCount != 1) {
      throw ArgumentError.value(countedReturns.data.poolCount,
          'countedReturns.data.poolCount', 'Must be one for a single pool.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localDebitCount =
        addInput('debitCount', debitCount, width: debitCount.width);
    late final Logic localCreditReturnCount;
    if (countedReturns == null) {
      this.countedReturns = null;
      localCreditReturnCount = addInput('creditReturnCount', creditReturnCount!,
          width: creditReturnCount.width);
    } else {
      this.countedReturns = addPairInterface(countedReturns, PairRole.consumer,
          uniquify: (original) => 'countedReturns_$original');
      localCreditReturnCount = this.countedReturns!.data.count;
    }
    final countWidth = max(1, (maximumCredits + 1).log2Ceil);
    final localClear = clear == null ? Const(0) : addInput('clear', clear);
    final localLoad = load == null ? Const(0) : addInput('load', load);
    final localLoadValue = loadValue == null
        ? Const(0, width: countWidth)
        : addInput('loadValue', loadValue, width: loadValue.width);
    final reinitializing =
        (localReset | localClear | localLoad).named('${name}_reinitializing');
    if (this.countedReturns != null) {
      this.countedReturns!.ready <= ~reinitializing;
    }
    final arithmeticWidth = max(
            countWidth,
            max(debitCount.width,
                max(localCreditReturnCount.width, localLoadValue.width))) +
        1;
    final countRegister = Logic(name: 'count_register', width: countWidth);
    final current =
        countRegister.zeroExtend(arithmeticWidth).named('${name}_current');
    final requestedDebits = localDebitCount
        .zeroExtend(arithmeticWidth)
        .named('${name}_requested_debits');
    final requestedReturns = this.countedReturns == null
        ? localCreditReturnCount
            .zeroExtend(arithmeticWidth)
            .named('${name}_requested_returns')
        : mux(
                this.countedReturns!.accepted,
                localCreditReturnCount.zeroExtend(arithmeticWidth),
                Const(0, width: arithmeticWidth))
            .named('${name}_requested_returns');
    final maximum = Const(maximumCredits, width: arithmeticWidth);
    late final Logic debitExceedsAvailable;
    late final Logic returnsExceedRoom;
    late final Logic requestedAcceptedDebits;
    late final Logic requestedAcceptedReturns;

    if (sameCyclePolicy == CreditSameCyclePolicy.debitThenReturn) {
      debitExceedsAvailable =
          current.lt(requestedDebits).named('${name}_debit_exceeds_available');
      requestedAcceptedDebits =
          violationPolicy == CountedCreditViolationPolicy.saturate
              ? mux(debitExceedsAvailable, current, requestedDebits)
                  .named('${name}_requested_accepted_debits')
              : mux(debitExceedsAvailable, Const(0, width: arithmeticWidth),
                      requestedDebits)
                  .named('${name}_requested_accepted_debits');
      final roomBeforeReturns =
          (maximum - current).named('${name}_room_before_returns');
      final roomAfterDebits = (roomBeforeReturns + requestedAcceptedDebits)
          .named('${name}_room_after_debits');
      returnsExceedRoom = roomAfterDebits
          .lt(requestedReturns)
          .named('${name}_returns_exceed_room');
      requestedAcceptedReturns =
          violationPolicy == CountedCreditViolationPolicy.saturate
              ? mux(returnsExceedRoom, roomAfterDebits, requestedReturns)
                  .named('${name}_requested_accepted_returns')
              : mux(returnsExceedRoom, Const(0, width: arithmeticWidth),
                      requestedReturns)
                  .named('${name}_requested_accepted_returns');
    } else {
      final debitExceedsPool =
          maximum.lt(requestedDebits).named('${name}_debit_exceeds_pool');
      final returnExceedsPool =
          maximum.lt(requestedReturns).named('${name}_return_exceeds_pool');
      final availableWithReturns =
          (current + requestedReturns).named('${name}_available_with_returns');
      debitExceedsAvailable =
          (debitExceedsPool | availableWithReturns.lt(requestedDebits))
              .named('${name}_debit_exceeds_available');
      final availableLimitWithDebits = (maximum + requestedDebits)
          .named('${name}_available_limit_with_debits');
      returnsExceedRoom = (returnExceedsPool |
              availableLimitWithDebits.lt(availableWithReturns))
          .named('${name}_returns_exceed_room');

      if (violationPolicy == CountedCreditViolationPolicy.reject) {
        final anyViolation = (debitExceedsAvailable | returnsExceedRoom)
            .named('${name}_any_violation');
        requestedAcceptedDebits =
            mux(anyViolation, Const(0, width: arithmeticWidth), requestedDebits)
                .named('${name}_requested_accepted_debits');
        requestedAcceptedReturns = mux(anyViolation,
                Const(0, width: arithmeticWidth), requestedReturns)
            .named('${name}_requested_accepted_returns');
      } else {
        final boundedReturns = mux(returnExceedsPool, maximum, requestedReturns)
            .named('${name}_bounded_returns');
        final boundedDebits = mux(debitExceedsPool, maximum, requestedDebits)
            .named('${name}_bounded_debits');
        final availableWithBoundedReturns = (current + boundedReturns)
            .named('${name}_available_with_bounded_returns');
        requestedAcceptedDebits = mux(
                availableWithBoundedReturns.lt(boundedDebits),
                availableWithBoundedReturns,
                boundedDebits)
            .named('${name}_requested_accepted_debits');
        final roomBeforeReturns =
            (maximum - current).named('${name}_room_before_returns');
        final roomAfterDebits = (roomBeforeReturns + requestedAcceptedDebits)
            .named('${name}_room_after_debits');
        requestedAcceptedReturns = mux(roomAfterDebits.lt(boundedReturns),
                roomAfterDebits, boundedReturns)
            .named('${name}_requested_accepted_returns');
      }
    }

    final acceptedDebits = mux(reinitializing, Const(0, width: arithmeticWidth),
            requestedAcceptedDebits)
        .named('${name}_accepted_debits');
    final acceptedReturns = mux(reinitializing,
            Const(0, width: arithmeticWidth), requestedAcceptedReturns)
        .named('${name}_accepted_returns');
    final countAfterReturns =
        (current + acceptedReturns).named('${name}_count_after_returns');
    final eventNextCount =
        (countAfterReturns - acceptedDebits).named('${name}_event_next_count');
    final requestedLoad = localLoadValue
        .zeroExtend(arithmeticWidth)
        .named('${name}_requested_load');
    final loadExceedsMaximum =
        maximum.lt(requestedLoad).named('${name}_load_exceeds_maximum');
    final boundedLoad = mux(loadExceedsMaximum, maximum, requestedLoad)
        .named('${name}_bounded_load');
    final nextCountBeforeClear = mux(localLoad, boundedLoad, eventNextCount)
        .named('${name}_next_count_before_clear');
    final nextCount = mux(localClear,
            Const(initialCredits, width: arithmeticWidth), nextCountBeforeClear)
        .named('${name}_next_count');

    addOutput('count', width: countWidth) <= countRegister;
    addOutput('acceptedDebitCount', width: countWidth) <=
        acceptedDebits.getRange(0, countWidth);
    addOutput('acceptedReturnCount', width: countWidth) <=
        acceptedReturns.getRange(0, countWidth);
    addOutput('available') <= countRegister.neq(0);
    addOutput('empty') <= countRegister.eq(0);
    addOutput('full') <= countRegister.eq(maximumCredits);
    addOutput('critical') <=
        (configuredCriticalThreshold == null
            ? Const(0)
            : countRegister
                .lte(Const(configuredCriticalThreshold, width: countWidth)));
    addOutput('underflow') <= ~reinitializing & debitExceedsAvailable;
    addOutput('overflow') <= ~reinitializing & returnsExceedRoom;
    addOutput('loadOutOfRange') <= localLoad & loadExceedsMaximum;

    Sequential(localClk, reset: localReset, resetValues: {
      countRegister: initialCredits
    }, [
      countRegister < nextCount.getRange(0, countWidth),
    ]);
  }
}
