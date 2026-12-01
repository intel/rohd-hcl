// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_token_bucket.dart
// Costed token-bucket admission for typed ready/valid traffic.
//
// 2026 August 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Gates a typed ready/valid channel with a periodically refilled token bucket.
///
/// `cost` is consumed only when a transfer is accepted. A transfer may use
/// tokens supplied by `refillGenerator` on that same edge. The component does
/// not retain payloads, so its downstream offer has the same contract as its
/// upstream offer.
///
/// The token accounting is a [TokenBucket]; this shell gates the channel's
/// transfer on that bucket's spend condition.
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

    final spend = Logic(name: '${name}_spend');
    final core = TokenBucket(
        clk: localClk,
        reset: localReset,
        spend: spend,
        cost: localCost,
        capacity: capacity,
        refillAmount: refillAmount,
        refillPeriod: refillPeriod,
        initialTokens: this.initialTokens,
        refillGenerator: refillGenerator,
        name: '${name}_core');

    // The payload is not retained, so one spend is both the upstream and the
    // downstream transfer and each handshake also depends on the opposite
    // boundary. Neither side is a plain ingress or egress of the core.
    spend <= this.upstream.valid & this.downstream.ready;
    this.downstream.valid <= this.upstream.valid & core.canSpend;
    this.downstream.data <= this.upstream.data;
    this.upstream.ready <= this.downstream.ready & core.canSpend;

    addOutput('tokens', width: core.tokens.width) <= core.tokens;
    addOutput('rateLimited') <= this.upstream.valid & ~core.canSpend;
  }
}
