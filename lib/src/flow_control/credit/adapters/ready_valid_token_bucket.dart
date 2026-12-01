// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_token_bucket.dart
// Costed token-bucket admission for typed ready/valid traffic.
//
// 2026 August 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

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

/// Gates a typed ready/valid channel with a periodically refilled token bucket.
///
/// `cost` is consumed only when a transfer is accepted. A transfer may use
/// tokens supplied by `refillGenerator` on that same edge. The component does
/// not retain payloads, so its downstream offer has the same contract as its
/// upstream offer.
/// {@category Flow Control}
class ReadyValidTokenBucket<LogicType extends Logic> extends Module {
  /// Maximum stored tokens.
  final int capacity;

  /// Tokens added every [refillPeriod] cycles.
  final int refillAmount;

  /// Number of cycles between refills.
  final int refillPeriod;

  /// Initial token count after reset.
  final int initialTokens;

  /// Typed upstream channel.
  late final ReadyValidInterface<LogicType> upstream;

  /// Typed downstream channel.
  late final ReadyValidInterface<LogicType> downstream;

  /// Current stored token count before the next periodic refill.
  Logic get tokens => output('tokens');

  /// High when a valid transfer is blocked for insufficient tokens.
  Logic get rateLimited => output('rateLimited');

  /// Creates a periodically refilled, saturating token bucket.
  ReadyValidTokenBucket(
      {required Logic clk,
      required Logic reset,
      required ReadyValidInterface<LogicType> upstream,
      required ReadyValidInterface<LogicType> downstream,
      required Logic cost,
      required this.capacity,
      required this.refillAmount,
      required this.refillPeriod,
      int? initialTokens,
      TokenBucketRefillGenerator? refillGenerator,
      String name = 'ready_valid_token_bucket'})
      : initialTokens = initialTokens ?? capacity,
        super(
            definitionName: 'ReadyValidTokenBucket_C${capacity}_R'
                '${refillAmount}_P${refillPeriod}_${upstream.data.name}',
            name: name) {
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

    upstream.requireProviderComposableWith(ReadyValidContract.validThenReady,
        consumerName: '$name upstream');
    downstream.requireConsumerComposableWith(ReadyValidContract.readyAndValid,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localCost = addInput('cost', cost, width: cost.width);
    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');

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
    final availableTokens = refilledTokens;
    final hasTokens = (~availableTokens
            .zeroExtend(calculationWidth)
            .lt(localCost.zeroExtend(calculationWidth)))
        .named('${name}_has_tokens');
    accepted <= this.upstream.valid & this.downstream.ready & hasTokens;

    final tokenOutput = addOutput('tokens', width: tokenWidth);
    final rateLimitedOutput = addOutput('rateLimited');
    tokenOutput <= tokenRegister;
    rateLimitedOutput <= this.upstream.valid & ~hasTokens;
    this.downstream.valid <= this.upstream.valid & hasTokens;
    this.downstream.data <= this.upstream.data;
    this.upstream.ready <= this.downstream.ready & hasTokens;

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
