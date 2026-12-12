// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// token_bucket.dart
// Protocol-neutral costed token-bucket rate-limit accounting.
//
// 2026 December 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';

/// Generates the number of tokens supplied to a bucket in the current cycle.
///
/// The returned logic must be `tokenWidth` bits wide. Stateful policies may
/// use `accepted` for transfer-gated state updates, but their current output
/// must not combinationally depend on `accepted`. The bucket saturates the
/// resulting balance to its configured capacity.
typedef TokenBucketRefillGenerator = Logic Function(
    {required Logic tokens,
    required Logic accepted,
    required Logic clk,
    required Logic reset,
    required int tokenWidth,
    required String name});

/// Creates a periodically refilled token-supply policy.
TokenBucketRefillGenerator periodicTokenBucketRefillGenerator(
        {required int refillAmount, required int refillPeriod}) =>
    (
        {required tokens,
        required accepted,
        required clk,
        required reset,
        required tokenWidth,
        required name}) {
      final timerWidth = max(1, refillPeriod.log2Ceil);
      final timer = Logic(name: '${name}_refill_timer', width: timerWidth);
      final refillDue = timer.eq(refillPeriod - 1).named('${name}_refill_due');
      Sequential(clk, reset: reset, resetValues: {
        timer: 0
      }, [
        If(refillDue,
            then: [timer < 0],
            orElse: [timer < timer + Const(1, width: timerWidth)])
      ]);
      return mux(
        refillDue,
        Logic.from(Const(refillAmount, width: tokenWidth)),
        Logic.from(Const(0, width: tokenWidth)),
      ).named('${name}_refill');
    };

/// A protocol-neutral, saturating token bucket for costed rate limiting.
///
/// The parent owns the single `spend` action and its `cost`. Asserting
/// `spend` while [canSpend] is high debits `cost` tokens on the next clock
/// edge. A `spend` offered while [canSpend] is low is ignored, so a parent
/// may drive `spend` from a boundary's transfer request without first
/// qualifying it.
///
/// Every cycle the refill policy supplies a number of tokens that is added
/// to the stored balance and saturated to [capacity]. [canSpend] is high
/// when that refilled balance is at least `cost`, so a spend may use tokens
/// supplied on the same edge and may fully drain the bucket. [canSpend]
/// depends combinationally on `cost` and on the refill supply, but never on
/// `spend`. A zero `cost` can always be spent and debits nothing; a `cost`
/// above [capacity] can never be spent.
///
/// On each edge the stored balance becomes the refilled balance, less `cost`
/// when the spend is taken. Reset restores [initialTokens] and restarts the
/// default periodic supply.
///
/// The default supply adds [refillAmount] tokens once every [refillPeriod]
/// cycles. A `refillGenerator` replaces it; the generator receives the taken
/// spend as `accepted`.
///
/// `ReadyValidTokenBucket` gates a ready/valid channel with this bucket.
/// {@category Flow Control}
class TokenBucket extends Module {
  /// Maximum stored tokens.
  final int capacity;

  /// Tokens added every [refillPeriod] cycles by the default supply.
  final int refillAmount;

  /// Number of cycles between refills of the default supply.
  final int refillPeriod;

  /// Token count after reset.
  final int initialTokens;

  /// High when the refilled balance funds the offered `cost`.
  Logic get canSpend => output('canSpend');

  /// Current stored token count before this cycle's refill.
  Logic get tokens => output('tokens');

  /// Creates a saturating token bucket driven by a `spend` action.
  TokenBucket(
      {required Logic clk,
      required Logic reset,
      required Logic spend,
      required Logic cost,
      required this.capacity,
      required this.refillAmount,
      required this.refillPeriod,
      int? initialTokens,
      TokenBucketRefillGenerator? refillGenerator,
      super.name = 'token_bucket'})
      : initialTokens = initialTokens ?? capacity,
        super(
            definitionName: 'TokenBucket_C${capacity}_R${refillAmount}_'
                'P${refillPeriod}_I${initialTokens ?? capacity}_'
                'W${cost.width}_'
                '${refillGenerator == null ? 'Periodic' : 'Custom'}') {
    if (capacity < 1) {
      throw ArgumentError.value(capacity, 'capacity', 'Must be at least one.');
    }
    if (refillAmount < 1 || refillAmount > capacity) {
      throw ArgumentError.value(
          refillAmount, 'refillAmount', 'Must be between one and capacity.');
    }
    if (refillPeriod < 1) {
      throw ArgumentError.value(
          refillPeriod, 'refillPeriod', 'Must be at least one cycle.');
    }
    if (this.initialTokens < 0 || this.initialTokens > capacity) {
      throw ArgumentError.value(this.initialTokens, 'initialTokens',
          'Must be between zero and capacity.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localSpend = addInput('spend', spend);
    final localCost = addInput('cost', cost, width: cost.width);

    final tokenWidth = (capacity + 1).log2Ceil;
    final tokenRegister = Logic(name: '${name}_tokens', width: tokenWidth);
    final accepted = Logic(name: '${name}_accepted');
    final effectiveRefillGenerator = refillGenerator ??
        periodicTokenBucketRefillGenerator(
            refillAmount: refillAmount, refillPeriod: refillPeriod);
    final refill = effectiveRefillGenerator(
            tokens: tokenRegister,
            accepted: accepted,
            clk: localClk,
            reset: localReset,
            tokenWidth: tokenWidth,
            name: name)
        .named('${name}_refill');
    if (refill.width != tokenWidth) {
      throw ArgumentError.value(refillGenerator, 'refillGenerator',
          'Must produce a $tokenWidth-bit token supply.');
    }
    final calculationWidth = max(tokenWidth, localCost.width) + 1;
    final refilledWide = (tokenRegister.zeroExtend(calculationWidth) +
            refill.zeroExtend(calculationWidth))
        .named('${name}_refilled_wide');
    final refilledTokens = mux(
            refilledWide.lt(Const(capacity + 1, width: calculationWidth)),
            refilledWide.getRange(0, tokenWidth),
            Const(capacity, width: tokenWidth))
        .named('${name}_refilled_tokens');
    final hasTokens = (~refilledTokens
            .zeroExtend(calculationWidth)
            .lt(localCost.zeroExtend(calculationWidth)))
        .named('${name}_has_tokens');
    accepted <= localSpend & hasTokens;

    addOutput('canSpend') <= hasTokens;
    addOutput('tokens', width: tokenWidth) <= tokenRegister;

    Sequential(localClk, reset: localReset, resetValues: {
      tokenRegister: this.initialTokens
    }, [
      If(accepted, then: [
        tokenRegister <
            (refilledTokens.zeroExtend(calculationWidth) -
                    localCost.zeroExtend(calculationWidth))
                .getRange(0, tokenWidth)
      ], orElse: [
        tokenRegister < refilledTokens
      ])
    ]);
  }
}
