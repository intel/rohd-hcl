// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_to_credit_adapter.dart
// Buffered ReadyValid-to-credit conversion.
//
// 2026 October 10
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/control/fifo_core_functor.dart';
import 'package:rohd_hcl/src/flow_control/credit/accounting/credit_same_cycle_policy.dart';
import 'package:rohd_hcl/src/flow_control/credit/transport/credit_interface.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Buffers ReadyValid ingress and emits only with legal downstream credit.
///
/// Storage [depth] is explicit. While full, a legal credited dequeue makes
/// upstream ready in the same cycle, permitting bubble-free replacement.
/// {@category Flow Control}
class ReadyValidToCreditAdapter<LogicType extends Logic> extends Module {
  /// Explicit input-buffer depth.
  final int depth;

  /// Resolved downstream reset credits.
  final int initialDownstreamCredits;

  /// Resolved downstream maximum credits.
  final int maximumDownstreamCredits;

  /// Resolved same-cycle eligibility.
  final CreditSameCyclePolicy sameCyclePolicy;

  late final ReadyValidInterface<LogicType> _upstream;
  late final CreditInterface<LogicType> _downstream;

  /// Buffered occupancy.
  Logic get occupancy => output('occupancy');

  /// Current downstream credits.
  Logic get downstreamCredits => output('downstreamCredits');

  /// Invalid downstream return indication.
  Logic get downstreamCreditOverflow => output('downstreamCreditOverflow');

  /// Creates a buffered ReadyValid-to-credit adapter.
  factory ReadyValidToCreditAdapter({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<LogicType> upstream,
    required CreditInterface<LogicType> downstream,
    required int depth,
    int? initialDownstreamCredits,
    int? maximumDownstreamCredits,
    CreditSameCyclePolicy? sameCyclePolicy,
    String name = 'ready_valid_to_credit_adapter',
  }) {
    if (depth < 1) {
      throw ArgumentError.value(depth, 'depth', 'Must be positive.');
    }
    if (!rohdPayloadsCompatible([upstream.data, downstream.data],
        ignoreConstantNames: true)) {
      throw ArgumentError('Adapter payload shapes must be compatible.');
    }
    final contract = downstream.contract.resolve(
      context: '$name downstream',
      initialCredits: initialDownstreamCredits,
      maximumCredits: maximumDownstreamCredits,
      sameCyclePolicy: sameCyclePolicy,
      defaultMaximumCredits: depth,
    );
    return ReadyValidToCreditAdapter<LogicType>._(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      depth: depth,
      contract: contract,
      name: name,
    );
  }

  ReadyValidToCreditAdapter._({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<LogicType> upstream,
    required CreditInterface<LogicType> downstream,
    required this.depth,
    required ResolvedCreditContract contract,
    required String name,
  })  : initialDownstreamCredits = contract.initialCredits,
        maximumDownstreamCredits = contract.maximumCredits,
        sameCyclePolicy = contract.sameCyclePolicy,
        super(
          definitionName: 'ReadyValidToCreditAdapter_fifo_core_D${depth}_'
              '${contract.configurationIdentity}_W${upstream.data.width}_'
              '${payloadShapeIdentity(upstream.data)}_'
              '${payloadShapeIdentity(downstream.data)}',
          name: name,
        ) {
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    upstream.requireProviderComposableWith(
      ReadyValidContract.readyAndValid,
      consumerName: name,
    );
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
    addOutput('occupancy', width: (depth + 1).log2Ceil);
    addOutput(
      'downstreamCredits',
      width: (maximumDownstreamCredits + 1).log2Ceil,
    );
    addOutput('downstreamCreditOverflow');

    final enqueue = Logic(name: '${name}_enqueue');
    final dequeue = Logic(name: '${name}_dequeue');
    final payload = _upstream.data.cloneTyped();
    final fifo = FifoCoreFunctor<LogicType>(
      depth: depth,
      generateOccupancy: true,
    ).construct(
      FifoCoreRequest<LogicType>(
        clk: localClk,
        reset: localReset,
        enqueue: enqueue,
        dequeue: dequeue,
        payload: payload,
        requirements: const FifoCoreRequirements(fullReplacement: true),
      ),
      name: '${name}_fifo',
    );
    ReadyValidIngressAttachmentPolicy<LogicType>(
      supportsSameCycleReplacement: true,
      storageDepth: depth,
    ).attach(
      upstream: _upstream,
      canAccept: fifo.canEnqueue,
      accept: enqueue,
      payload: payload,
    );
    final egress =
        CreditEgressAttachmentPolicy<LogicType>(contract: contract).attach(
      clk: localClk,
      reset: localReset,
      downstream: _downstream,
      offerValid: fifo.outputValid,
      payload: fifo.output,
      emit: dequeue,
      name: '${name}_egress',
    );
    occupancy <= fifo.occupancy!;
    downstreamCredits <= egress.counter.count;
    downstreamCreditOverflow <= egress.counter.overflow;
  }
}
