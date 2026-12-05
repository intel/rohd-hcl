// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_fifo.dart
// Buffered credit-to-credit payload channel.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/control/fifo_core_functor.dart';
import 'package:rohd_hcl/src/flow_control/credit/accounting/credit_counter.dart';
import 'package:rohd_hcl/src/flow_control/credit/accounting/credit_same_cycle_policy.dart';
import 'package:rohd_hcl/src/flow_control/credit/control/credit_admission_calculation.dart';
import 'package:rohd_hcl/src/flow_control/credit/transport/credit_interface.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A stored credit-channel FIFO with credited ingress and egress.
///
/// The upstream provider is expected to start with [depth] credits. Every
/// stored dequeue returns exactly one upstream credit. An upstream `valid`
/// received without storage capacity asserts [overflow] and is not retained.
///
/// Downstream sends consume a configured credit balance. With the default
/// [CreditSameCyclePolicy.atomicNet], `downstream.creditReturn` has a
/// combinational path through bounded credit eligibility to `downstream.valid`,
/// allowing a legal return to fund a send on the same edge. Select
/// [CreditSameCyclePolicy.debitThenReturn] to make returned credits available
/// only after the edge and remove that path.
/// {@category Flow Control}
class CreditFifo<LogicType extends Logic> extends Module {
  /// Number of payload entries retained by this FIFO.
  final int depth;

  /// Downstream credit balance restored by reset.
  final int initialDownstreamCredits;

  /// Maximum tracked downstream credit balance.
  final int maximumDownstreamCredits;

  /// Eligibility rule for simultaneous downstream send and credit return.
  final CreditSameCyclePolicy sameCyclePolicy;

  late final CreditInterface<LogicType> _upstream;
  late final CreditInterface<LogicType> _downstream;

  /// High for an upstream transfer presented without storage capacity.
  Logic get overflow => output('overflow');

  /// High when all storage entries are occupied.
  Logic get full => output('full');

  /// High when no payload is retained.
  Logic get empty => output('empty');

  /// Number of retained payloads.
  Logic get occupancy => output('occupancy');

  /// Current downstream credit balance.
  Logic get downstreamCredits => output('downstreamCredits');

  /// High for a downstream credit return above the configured maximum.
  Logic get downstreamCreditOverflow => output('downstreamCreditOverflow');

  /// Creates a buffered credit-to-credit FIFO.
  CreditFifo({
    required Logic clk,
    required Logic reset,
    required CreditInterface<LogicType> upstream,
    required CreditInterface<LogicType> downstream,
    required int depth,
    int? initialDownstreamCredits,
    int? maximumDownstreamCredits,
    CreditSameCyclePolicy? sameCyclePolicy,
    String name = 'credit_fifo',
  }) : this._resolved(
          clk: clk,
          reset: reset,
          upstream: upstream,
          downstream: downstream,
          depth: depth,
          downstreamContract: _resolveConfiguration(
            upstream: upstream,
            downstream: downstream,
            depth: depth,
            initialDownstreamCredits: initialDownstreamCredits,
            maximumDownstreamCredits: maximumDownstreamCredits,
            sameCyclePolicy: sameCyclePolicy,
            name: name,
          ),
          name: name,
        );

  static ResolvedCreditContract _resolveConfiguration<LogicType extends Logic>({
    required CreditInterface<LogicType> upstream,
    required CreditInterface<LogicType> downstream,
    required int depth,
    required int? initialDownstreamCredits,
    required int? maximumDownstreamCredits,
    required CreditSameCyclePolicy? sameCyclePolicy,
    required String name,
  }) {
    if (depth < 1) {
      throw ArgumentError.value(depth, 'depth', 'Must be at least one.');
    }
    if (!rohdPayloadsCompatible([upstream.data, downstream.data],
        ignoreConstantNames: true)) {
      throw ArgumentError('Credit FIFO payload shapes must be compatible.');
    }
    upstream.contract.requireConfiguration(
      initialCredits: depth,
      maximumCredits: depth,
      context: '$name upstream',
    );
    final resolved = downstream.contract.resolve(
      initialCredits: initialDownstreamCredits,
      maximumCredits: maximumDownstreamCredits,
      sameCyclePolicy: sameCyclePolicy,
      defaultMaximumCredits: depth,
      context: '$name downstream',
    );
    return resolved;
  }

  CreditFifo._resolved({
    required Logic clk,
    required Logic reset,
    required CreditInterface<LogicType> upstream,
    required CreditInterface<LogicType> downstream,
    required this.depth,
    required ResolvedCreditContract downstreamContract,
    required String name,
  })  : initialDownstreamCredits = downstreamContract.initialCredits,
        maximumDownstreamCredits = downstreamContract.maximumCredits,
        sameCyclePolicy = downstreamContract.sameCyclePolicy,
        super(
          definitionName: 'CreditFifo_fifo_core_D${depth}_'
              'R1_B0_S1_O1_E0_'
              '${downstreamContract.configurationIdentity}_'
              'W${upstream.data.width}_${payloadShapeIdentity(upstream.data)}_'
              '${payloadShapeIdentity(downstream.data)}',
          name: name,
        ) {
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    _upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    _downstream = addPairInterface(
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    addOutput('overflow');
    addOutput('full');
    addOutput('empty');
    addOutput('occupancy', width: (depth + 1).log2Ceil);
    addOutput(
      'downstreamCredits',
      width: (maximumDownstreamCredits + 1).log2Ceil,
    );
    addOutput('downstreamCreditOverflow');

    final enqueue = Logic(name: '${name}_enqueue');
    final dequeue = Logic(name: '${name}_dequeue');
    final payload = _upstream.data.cloneTyped();
    final coreFunctor = FifoCoreFunctor<LogicType>(
      depth: depth,
      generateOccupancy: true,
    );
    final binding = coreFunctor.construct(
      FifoCoreRequest<LogicType>(
        clk: localClk,
        reset: localReset,
        enqueue: enqueue,
        dequeue: dequeue,
        payload: payload,
        requirements: const FifoCoreRequirements(fullReplacement: true),
      ),
      name: '${name}_core',
    );
    final creditCounter = CreditCounter(
      clk: localClk,
      reset: localReset,
      debit: dequeue,
      creditReturn: _downstream.creditReturn,
      maximumCredits: maximumDownstreamCredits,
      initialCredits: initialDownstreamCredits,
      sameCyclePolicy: sameCyclePolicy,
      name: '${name}_downstream_credit_counter',
    );
    final emissionEligible = creditRequirementIsMet(
      currentCredits: creditCounter.count,
      requirement: Const(1),
      returnsThisCycle: _downstream.creditReturn,
      maximumCredits: maximumDownstreamCredits,
      sameCyclePolicy: sameCyclePolicy,
      name: '${name}_emission_eligible',
    );
    final emit = (binding.outputValid & emissionEligible).named('${name}_emit');

    dequeue <= emit;
    enqueue <= _upstream.valid & binding.canEnqueue;
    payload <= _upstream.data;
    _upstream.creditReturn <= binding.slotReleased;
    _downstream.valid <= emit;
    _downstream.data <= binding.output;

    overflow <= _upstream.valid & ~binding.canEnqueue;
    full <= binding.full;
    empty <= binding.empty;
    occupancy <= binding.occupancy!;
    downstreamCredits <= creditCounter.count;
    downstreamCreditOverflow <= creditCounter.overflow;
  }
}
