// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_credit_gate.dart
// Costed ready/valid admission using one credit pool.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/flow_control/credit/control/credit_admission_calculation.dart';

/// Derives the credit cost of the current ready/valid payload.
typedef ReadyValidCreditCostGenerator<LogicType extends Logic> = Logic Function(
    LogicType data);

/// Admits ready/valid transfers only when their complete credit cost is met.
///
/// The gate does not retain payloads. `costGenerator` must be combinational and
/// produce a stable cost whenever the upstream offer must remain stable. Cost
/// is debited only on an accepted downstream transfer. Counted return events
/// replenish the same single pool.
///
/// Credit cost and payload shape are separate axes. For example, this gate may
/// carry [CompactedLanes] and use [CompactedLanes.validCount] as the cost, but
/// a fixed-cost transaction can carry the same payload with a cost of one.
/// {@category Flow Control}
class ReadyValidCreditGate<LogicType extends Logic> extends Module {
  /// Maximum credit balance.
  final int maximumCredits;

  /// Balance restored by reset and synchronous clear.
  final int initialCredits;

  /// Optional balance at or below which [critical] is asserted.
  final int? criticalThreshold;

  /// Same-cycle eligibility rule used by the accounting counter.
  final CreditSameCyclePolicy sameCyclePolicy;

  /// Typed upstream channel.
  late final ReadyValidInterface<LogicType> upstream;

  /// Typed downstream channel.
  late final ReadyValidInterface<LogicType> downstream;

  /// Counted returned-credit input.
  late final ReadyValidInterface<CreditReturnEvent> creditReturns;

  /// Current available credit balance.
  Logic get credits => output('credits');

  /// Cost debited by the current accepted transfer, otherwise zero.
  Logic get acceptedCost => output('acceptedCost');

  /// High when an upstream offer cannot meet its complete cost.
  Logic get creditLimited => output('creditLimited');

  /// High when [credits] is at or below [criticalThreshold].
  Logic get critical => output('critical');

  /// Return-count overflow reported by the accounting counter.
  Logic get overflow => output('overflow');

  /// Invalid load reported by the accounting counter.
  Logic get loadOutOfRange => output('loadOutOfRange');

  /// Creates a costed ready/valid credit gate.
  ReadyValidCreditGate(
      {required Logic clk,
      required Logic reset,
      required ReadyValidInterface<LogicType> upstream,
      required ReadyValidInterface<LogicType> downstream,
      required ReadyValidInterface<CreditReturnEvent> creditReturns,
      required ReadyValidCreditCostGenerator<LogicType> costGenerator,
      required this.maximumCredits,
      required this.initialCredits,
      this.criticalThreshold,
      Logic? clear,
      Logic? load,
      Logic? loadValue,
      CountedCreditViolationPolicy violationPolicy =
          CountedCreditViolationPolicy.reject,
      this.sameCyclePolicy = CreditSameCyclePolicy.debitThenReturn,
      String name = 'ready_valid_credit_gate'})
      : super(
            definitionName: 'ReadyValidCreditGate_M$maximumCredits'
                '_I${initialCredits}_${upstream.data.name}'
                '_R${creditReturns.data.countWidth}',
            name: name) {
    if (creditReturns.data.poolCount != 1) {
      throw ArgumentError.value(creditReturns.data.poolCount,
          'creditReturns.data.poolCount', 'Must be one for a single pool.');
    }

    upstream.requireProviderComposableWith(ReadyValidContract.validThenReady,
        consumerName: '$name upstream');
    downstream.requireConsumerComposableWith(ReadyValidContract.readyAndValid,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localClear = clear == null ? null : addInput('clear', clear);
    final localLoad = load == null ? null : addInput('load', load);
    final localLoadValue = loadValue == null
        ? null
        : addInput('loadValue', loadValue, width: loadValue.width);
    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');
    this.creditReturns = addPairInterface(creditReturns, PairRole.consumer,
        uniquify: (original) => 'creditReturns_$original');

    final cost = costGenerator(this.upstream.data).named('${name}_cost');
    if (cost.width < 1) {
      throw ArgumentError.value(
          cost.width, 'costGenerator', 'Must produce at least one bit.');
    }
    final debitCount = Logic(name: '${name}_debit_count', width: cost.width);
    final counter = CountedCreditCounter(
        clk: localClk,
        reset: localReset,
        clear: localClear,
        load: localLoad,
        loadValue: localLoadValue,
        debitCount: debitCount,
        countedReturns: this.creditReturns,
        maximumCredits: maximumCredits,
        initialCredits: initialCredits,
        criticalThreshold: criticalThreshold,
        violationPolicy: violationPolicy,
        sameCyclePolicy: sameCyclePolicy,
        name: '${name}_counter');
    final returnedThisCycle = mux(
            this.creditReturns.accepted,
            this.creditReturns.data.count,
            Const(0, width: this.creditReturns.data.count.width))
        .named('${name}_returned_this_cycle');
    final hasCredits = creditRequirementIsMet(
      currentCredits: counter.count,
      requirement: cost,
      returnsThisCycle: returnedThisCycle,
      maximumCredits: maximumCredits,
      sameCyclePolicy: sameCyclePolicy,
      name: '${name}_has_credits',
    );
    final accepted = (this.upstream.valid & this.downstream.ready & hasCredits)
        .named('${name}_accepted');

    debitCount <= mux(accepted, cost, Const(0, width: cost.width));
    this.downstream.valid <= this.upstream.valid & hasCredits;
    this.downstream.data <= this.upstream.data;
    this.upstream.ready <= this.downstream.ready & hasCredits;
    addOutput('credits', width: counter.count.width) <= counter.count;
    addOutput('acceptedCost', width: cost.width) <= debitCount;
    addOutput('creditLimited') <= this.upstream.valid & ~hasCredits;
    addOutput('critical') <= counter.critical;
    addOutput('overflow') <= counter.overflow;
    addOutput('loadOutOfRange') <= counter.loadOutOfRange;
  }
}
