// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_multi_pool_credit_gate.dart
// Atomic ready/valid admission using independently accounted credit pools.
//
// 2026 August 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Derives one credit requirement for every pool from a ready/valid payload.
typedef ReadyValidMultiPoolCreditRequirementGenerator<LogicType extends Logic>
    = List<Logic> Function(LogicType data);

String _criticalThresholdName(List<int>? thresholds) =>
    thresholds == null ? 'N' : thresholds.join('x');

/// Atomically reserves credits from multiple pools for one ready/valid item.
///
/// A transfer is admitted only when every pool can satisfy its complete
/// requirement. All non-zero requirements are then debited on the same edge,
/// so a transaction can never reserve only a subset of its resources.
/// Counted return events replenish the pool selected by
/// `CreditReturnEvent.pool`. Alternatively, `creditReturnCounts` supplies one
/// counted return input per pool, allowing all pools to replenish together.
/// {@category Flow Control}
class ReadyValidMultiPoolCreditGate<LogicType extends Logic> extends Module {
  /// Maximum balance for each pool.
  final List<int> maximumCredits;

  /// Balance restored by reset for each pool.
  final List<int> initialCredits;

  /// Optional balance at or below which each corresponding [critical] bit is
  /// asserted.
  final List<int>? criticalThresholds;

  /// Same-cycle eligibility rule used by every pool counter.
  final CreditSameCyclePolicy sameCyclePolicy;

  /// Number of independently accounted pools.
  int get poolCount => maximumCredits.length;

  /// Typed upstream channel.
  late final ReadyValidInterface<LogicType> upstream;

  /// Typed downstream channel.
  late final ReadyValidInterface<LogicType> downstream;

  /// Counted, pool-attributed returned-credit input.
  late final ReadyValidInterface<CreditReturnEvent>? creditReturns;

  /// Current balances, indexed by pool.
  late final LogicArray credits;

  /// Requirements derived from the current upstream payload.
  late final LogicArray requirements;

  /// Requirements committed by the current accepted transfer, otherwise zero.
  late final LogicArray acceptedDebitCounts;

  /// Low-water indication for each pool.
  late final LogicArray critical;

  /// One accounting-underflow diagnostic bit per pool.
  late final LogicArray underflow;

  /// One accounting-overflow diagnostic bit per pool.
  late final LogicArray overflow;

  /// High when at least one pool cannot satisfy a valid upstream item.
  Logic get creditLimited => output('creditLimited');

  /// High when an accepted return event selects no configured pool.
  Logic get invalidReturnPool => output('invalidReturnPool');

  /// Creates an atomic multi-pool credit gate.
  ReadyValidMultiPoolCreditGate(
      {required Logic clk,
      required Logic reset,
      required ReadyValidInterface<LogicType> upstream,
      required ReadyValidInterface<LogicType> downstream,
      required ReadyValidMultiPoolCreditRequirementGenerator<LogicType>
          requirementGenerator,
      required List<int> maximumCredits,
      required List<int> initialCredits,
      ReadyValidInterface<CreditReturnEvent>? creditReturns,
      List<Logic>? creditReturnCounts,
      List<int>? criticalThresholds,
      this.sameCyclePolicy = CreditSameCyclePolicy.debitThenReturn,
      String name = 'ready_valid_multi_pool_credit_gate'})
      : maximumCredits = List.unmodifiable(maximumCredits),
        initialCredits = List.unmodifiable(initialCredits),
        criticalThresholds = criticalThresholds == null
            ? null
            : List.unmodifiable(criticalThresholds),
        super(
            definitionName: 'ReadyValidMultiPoolCreditGate_P'
                '${maximumCredits.length}_M${maximumCredits.join('x')}'
                '_I${initialCredits.join('x')}'
                '_T${_criticalThresholdName(criticalThresholds)}'
                '_R${creditReturnCounts == null ? 'E' : 'V'}'
                '_${upstream.data.name}',
            name: name) {
    if (this.maximumCredits.isEmpty ||
        this.maximumCredits.length != this.initialCredits.length) {
      throw ArgumentError(
          'maximumCredits and initialCredits must have equal non-zero length.');
    }
    if (this.criticalThresholds != null &&
        this.criticalThresholds!.length != poolCount) {
      throw ArgumentError(
          'criticalThresholds must have one entry per credit pool.');
    }
    if ((creditReturns == null) == (creditReturnCounts == null)) {
      throw ArgumentError('Provide exactly one of creditReturns or '
          'creditReturnCounts.');
    }
    for (var pool = 0; pool < poolCount; pool++) {
      if (this.maximumCredits[pool] < 1) {
        throw ArgumentError.value(this.maximumCredits[pool],
            'maximumCredits[$pool]', 'Must be at least one.');
      }
      if (this.initialCredits[pool] < 0 ||
          this.initialCredits[pool] > this.maximumCredits[pool]) {
        throw ArgumentError.value(this.initialCredits[pool],
            'initialCredits[$pool]', 'Must fit the corresponding pool.');
      }
    }
    if (creditReturns != null && creditReturns.data.poolCount != poolCount) {
      throw ArgumentError.value(creditReturns.data.poolCount,
          'creditReturns.data.poolCount', 'Must match the number of pools.');
    }
    if (creditReturnCounts != null && creditReturnCounts.length != poolCount) {
      throw ArgumentError(
          'creditReturnCounts must have one count signal per credit pool.');
    }

    upstream.requireProviderComposableWith(ReadyValidContract.validThenReady,
        consumerName: '$name upstream');
    downstream.requireConsumerComposableWith(ReadyValidContract.readyAndValid,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');
    if (creditReturns == null) {
      this.creditReturns = null;
    } else {
      this.creditReturns = addPairInterface(creditReturns, PairRole.consumer,
          uniquify: (original) => 'creditReturns_$original');
    }
    final localCreditReturnCounts = creditReturnCounts == null
        ? null
        : List<Logic>.generate(
            poolCount,
            (pool) => addInput(
                'creditReturnCount_$pool', creditReturnCounts[pool],
                width: creditReturnCounts[pool].width));

    final generatedPoolRequirements = requirementGenerator(this.upstream.data);
    if (generatedPoolRequirements.length != poolCount ||
        generatedPoolRequirements.any((requirement) => requirement.width < 1)) {
      throw ArgumentError.value(requirementGenerator, 'requirementGenerator',
          'Must produce one non-empty requirement for every pool.');
    }
    final poolRequirements = List<Logic>.generate(
        poolCount,
        (pool) =>
            generatedPoolRequirements[pool].named('${name}_requirement_$pool'));

    late final Logic returnAccepted;
    late final Logic validReturnPool;
    late final List<Logic> returnCounts;
    if (this.creditReturns == null) {
      returnAccepted = Const(0);
      validReturnPool = Const(1);
      returnCounts = localCreditReturnCounts!;
    } else {
      returnAccepted = Logic(name: '${name}_return_accepted');
      this.creditReturns!.ready <= ~localReset;
      returnAccepted <= this.creditReturns!.accepted;
      final returnPoolMatches = List.generate(
          poolCount,
          (pool) => this
              .creditReturns!
              .data
              .pool
              .eq(Const(pool, width: this.creditReturns!.data.pool.width))
              .named('${name}_return_pool_matches_$pool'));
      validReturnPool =
          returnPoolMatches.rconcat().or().named('${name}_valid_return_pool');
      returnCounts = List.generate(
          poolCount,
          (pool) => mux(
                  returnAccepted & returnPoolMatches[pool],
                  this.creditReturns!.data.count,
                  Const(0, width: this.creditReturns!.data.count.width))
              .named('${name}_return_count_$pool'));
    }
    final commitRequest = (this.upstream.valid & this.downstream.ready)
        .named('${name}_commit_request');
    final controller = MultiPoolCreditAdmissionController(
      clk: localClk,
      reset: localReset,
      requirements: poolRequirements,
      commit: commitRequest,
      creditReturnCounts: returnCounts,
      maximumCredits: this.maximumCredits,
      initialCredits: this.initialCredits,
      criticalThresholds: this.criticalThresholds,
      sameCyclePolicy: sameCyclePolicy,
      name: '${name}_controller',
    );
    requirements = addOutputArray(
      'requirements',
      dimensions: [poolCount],
      elementWidth: controller.debitCounts.elementWidth,
    );
    acceptedDebitCounts = addOutputArray(
      'acceptedDebitCounts',
      dimensions: [poolCount],
      elementWidth: controller.debitCounts.elementWidth,
    );
    credits = addOutputArray(
      'credits',
      dimensions: [poolCount],
      elementWidth: controller.credits.elementWidth,
    );
    critical = addOutputArray('critical', dimensions: [poolCount]);
    underflow = addOutputArray('underflow', dimensions: [poolCount]);
    overflow = addOutputArray('overflow', dimensions: [poolCount]);
    addOutput('creditLimited');
    addOutput('invalidReturnPool');

    for (var pool = 0; pool < poolCount; pool++) {
      requirements.elements[pool] <=
          poolRequirements[pool]
              .zeroExtend(controller.debitCounts.elementWidth);
      acceptedDebitCounts.elements[pool] <=
          controller.debitCounts.elements[pool];
      credits.elements[pool] <= controller.credits.elements[pool];
      critical.elements[pool] <= controller.critical.elements[pool];
      underflow.elements[pool] <= controller.underflow.elements[pool];
      overflow.elements[pool] <= controller.overflow.elements[pool];
    }
    this.downstream.valid <= this.upstream.valid & controller.canCommit;
    this.downstream.data <= this.upstream.data;
    this.upstream.ready <= this.downstream.ready & controller.canCommit;
    creditLimited <= this.upstream.valid & ~controller.canCommit;
    invalidReturnPool <= returnAccepted & ~validReturnPool;
  }
}
