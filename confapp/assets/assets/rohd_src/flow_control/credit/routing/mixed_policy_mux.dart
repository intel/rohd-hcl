// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// mixed_policy_mux.dart
// Mixed-protocol N-to-1 policy mux shells.
//
// 2026 October 10
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/arbitration/arbitration_policy.dart';
import 'package:rohd_hcl/src/flow_control/arbitration/policy_arbiter.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/control/fifo_core_functor.dart';
import 'package:rohd_hcl/src/flow_control/control/policy_mux_core.dart';
import 'package:rohd_hcl/src/flow_control/credit/accounting/credit_same_cycle_policy.dart';
import 'package:rohd_hcl/src/flow_control/credit/transport/credit_interface.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

List<int> _resolveInputDepths<LogicType extends Logic>({
  required List<CreditInterface<LogicType>> upstreams,
  required int? inputDepth,
  required List<int>? inputDepths,
  required String name,
}) {
  if (upstreams.isEmpty) {
    throw ArgumentError.value(upstreams, 'upstreams', 'Must not be empty.');
  }
  if (inputDepth != null && inputDepths != null) {
    throw ArgumentError('Specify inputDepth or inputDepths, not both.');
  }
  final depths = List<int>.unmodifiable(
    inputDepths ?? List<int>.filled(upstreams.length, inputDepth ?? 1),
  );
  if (depths.length != upstreams.length || depths.any((depth) => depth < 1)) {
    throw ArgumentError.value(
      inputDepths,
      'inputDepths',
      'Must provide one positive depth per input.',
    );
  }
  for (var index = 0; index < upstreams.length; index++) {
    if (!upstreams[index].contract.isSpecified) {
      throw ArgumentError('$name upstream $index requires CreditContract.');
    }
    upstreams[index].contract.requireConfiguration(
          initialCredits: depths[index],
          maximumCredits: depths[index],
          context: '$name upstream $index',
        );
  }
  return depths;
}

String _depthId(
  int count,
  int? inputDepth,
  List<int>? inputDepths,
) =>
    (inputDepths ?? List<int>.filled(count, inputDepth ?? 1)).join('_');

String _policyInputId(List<Logic> inputs) =>
    inputs.isEmpty ? 'none' : inputs.map((input) => input.width).join('_');

ArbitrationRetentionPolicy _resolveReadyValidRetention(
  ReadyValidInterface<Logic> downstream,
  ArbitrationRetentionPolicy requested,
) {
  final requiresStableOffer =
      downstream.contract.validMustRemainAssertedWhileStalled ||
          downstream.contract.payloadMustRemainStableWhileStalled;
  if (requiresStableOffer &&
      requested == ArbitrationRetentionPolicy.lockUntilRelease) {
    throw ArgumentError.value(
      requested,
      'retentionPolicy',
      'CreditToReadyValidPolicyMux cannot safely expose an externally '
          'released owner as an irrevocable stalled offer. Use PolicyMuxCore '
          'with a topology-specific shell that coordinates lock release and '
          'output retention.',
    );
  }
  return requiresStableOffer && requested == ArbitrationRetentionPolicy.none
      ? ArbitrationRetentionPolicy.holdUntilAccepted
      : requested;
}

String _retentionId(
  ReadyValidInterface<Logic> downstream,
  ArbitrationRetentionPolicy requested,
) =>
    _resolveReadyValidRetention(downstream, requested).name;

int _requireReadyValidInputs<LogicType extends Logic>(
  List<ReadyValidInterface<LogicType>> upstreams,
) {
  if (upstreams.isEmpty) {
    throw ArgumentError('upstreams must not be empty.');
  }
  return upstreams.length;
}

ResolvedCreditContract _resolveCreditOutput<LogicType extends Logic>({
  required CreditInterface<LogicType> downstream,
  required int? initialCredits,
  required int? maximumCredits,
  required CreditSameCyclePolicy? sameCyclePolicy,
  required String name,
}) =>
    downstream.contract.resolve(
      context: '$name downstream',
      initialCredits: initialCredits,
      maximumCredits: maximumCredits,
      sameCyclePolicy: sameCyclePolicy,
    );

/// Buffered credited inputs feeding a ReadyValid policy mux.
/// {@category Flow Control}
class CreditToReadyValidPolicyMux<LogicType extends Logic> extends Module {
  /// Number of sources.
  final int inputCount;

  /// Explicit per-source FIFO depths.
  final List<int> inputDepths;

  /// Arbitration policy.
  final ArbitrationPolicy policy;

  /// Effective ownership-retention behavior.
  final ArbitrationRetentionPolicy retentionPolicy;

  late final List<CreditInterface<LogicType>> _upstreams;
  late final ReadyValidInterface<LogicType> _downstream;
  late final List<Logic> _occupancies;

  /// Active grant.
  Logic get grant => output('grant');

  /// Policy candidate.
  Logic get candidate => output('candidate');

  /// Retained or current selection.
  Logic get selection => output('selection');

  /// Accepted grant.
  Logic get acceptedGrant => output('acceptedGrant');

  /// Policy completion grant.
  Logic get completedGrant => output('completedGrant');

  /// High while ownership is retained.
  Logic get locked => output('locked');

  /// Input protocol overflow bits.
  Logic get overflow => output('overflow');

  /// Per-source occupancies.
  List<Logic> get occupancies => UnmodifiableListView(_occupancies);

  /// Creates a credited-input ReadyValid-output policy mux.
  CreditToReadyValidPolicyMux({
    required Logic clk,
    required Logic reset,
    required List<CreditInterface<LogicType>> upstreams,
    required ReadyValidInterface<LogicType> downstream,
    required this.policy,
    int? inputDepth,
    List<int>? inputDepths,
    ArbitrationAdvanceMode advanceMode = ArbitrationAdvanceMode.onAccepted,
    ArbitrationRetentionPolicy retentionPolicy =
        ArbitrationRetentionPolicy.none,
    List<Logic> policyInputs = const [],
    Logic? complete,
    Logic? captureOwner,
    Logic? releaseOwner,
    String name = 'credit_to_ready_valid_policy_mux',
    String? definitionName,
  })  : inputCount = upstreams.length,
        inputDepths = _resolveInputDepths(
          upstreams: upstreams,
          inputDepth: inputDepth,
          inputDepths: inputDepths,
          name: name,
        ),
        retentionPolicy = _resolveReadyValidRetention(
          downstream,
          retentionPolicy,
        ),
        super(
          definitionName: definitionName ??
              'CreditToReadyValidPolicyMux_policy_mux_core_'
                  'N${upstreams.length}_'
                  'D${_depthId(upstreams.length, inputDepth, inputDepths)}_'
                  'P${policy.identity}_A${advanceMode.name}_'
                  'R${_retentionId(downstream, retentionPolicy)}_'
                  'I${_policyInputId(policyInputs)}_'
                  'W${upstreams.first.data.width}_'
                  '${payloadShapesIdentity([
                    ...upstreams.map((port) => port.data),
                    downstream.data
                  ])}',
          name: name,
        ) {
    if (advanceMode == ArbitrationAdvanceMode.onGrant) {
      throw ArgumentError('onGrant cannot represent accepted RV service.');
    }
    if (!rohdPayloadsCompatible(
        [...upstreams.map((port) => port.data), downstream.data],
        ignoreConstantNames: true)) {
      throw ArgumentError('Mux payload shapes must be compatible.');
    }
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    _upstreams = UnmodifiableListView([
      for (var index = 0; index < inputCount; index++)
        addPairInterface(
          upstreams[index],
          PairRole.consumer,
          uniquify: (original) => 'upstream_${index}_$original',
        ),
    ]);
    _downstream = addPairInterface(
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    final localPolicyInputs = [
      for (var index = 0; index < policyInputs.length; index++)
        addInput(
          'policyInput_$index',
          policyInputs[index],
          width: policyInputs[index].width,
        ),
    ];
    final localComplete =
        complete == null ? null : addInput('complete', complete);
    final localCapture =
        captureOwner == null ? null : addInput('captureOwner', captureOwner);
    final localRelease =
        releaseOwner == null ? null : addInput('releaseOwner', releaseOwner);
    addOutput('grant', width: inputCount);
    addOutput('candidate', width: inputCount);
    addOutput('selection', width: inputCount);
    addOutput('acceptedGrant', width: inputCount);
    addOutput('completedGrant', width: inputCount);
    addOutput('locked');
    addOutput('overflow', width: inputCount);
    _occupancies = [
      for (var index = 0; index < inputCount; index++)
        addOutput(
          'occupancy_$index',
          width: (this.inputDepths[index] + 1).log2Ceil,
        ),
    ];

    final enqueue = List.generate(
      inputCount,
      (index) => Logic(name: '${name}_enqueue_$index'),
    );
    final dequeue = List.generate(
      inputCount,
      (index) => Logic(name: '${name}_dequeue_$index'),
    );
    final fifoPayloads = [
      for (final upstream in _upstreams) upstream.data.cloneTyped(),
    ];
    final fifos = [
      for (var index = 0; index < inputCount; index++)
        FifoCoreFunctor<LogicType>(
          depth: this.inputDepths[index],
          generateOccupancy: true,
        ).construct(
          FifoCoreRequest(
            clk: localClk,
            reset: localReset,
            enqueue: enqueue[index],
            dequeue: dequeue[index],
            payload: fifoPayloads[index],
            requirements: const FifoCoreRequirements(fullReplacement: true),
          ),
          name: '${name}_fifo_$index',
        ),
    ];
    final overflowBits = List.generate(
      inputCount,
      (index) => Logic(name: '${name}_overflow_$index'),
    );
    for (var index = 0; index < inputCount; index++) {
      CreditIngressAttachmentPolicy<LogicType>(
        capacity: this.inputDepths[index],
      ).attach(
        upstream: _upstreams[index],
        canAccept: fifos[index].canEnqueue,
        slotReleased: fifos[index].slotReleased,
        accept: enqueue[index],
        payload: fifoPayloads[index],
        overflow: overflowBits[index],
        name: '$name upstream $index',
      );
      _occupancies[index] <= fifos[index].occupancy!;
    }

    final service = Logic(name: '${name}_service');
    final headPayloads = [
      for (final upstream in _upstreams) upstream.data.cloneTyped(),
    ];
    final completionAction =
        localComplete == null ? null : Logic(name: '${name}_complete_action');
    final core = PolicyMuxCoreFunctor<LogicType>(
      inputCount: inputCount,
      policy: policy,
      advanceMode: advanceMode,
      retentionPolicy: this.retentionPolicy,
      policyInputWidths: localPolicyInputs.map((input) => input.width).toList(),
    ).construct(
      PolicyMuxCoreRequest(
        clk: localClk,
        reset: localReset,
        payloads: headPayloads,
        requests: fifos.map((fifo) => fifo.outputValid).toList(),
        service: service,
        policyInputs: localPolicyInputs,
        complete: completionAction,
        captureOwner: localCapture,
        releaseOwner: localRelease,
      ),
      name: '${name}_core',
    );
    final transfer = Logic(name: '${name}_transfer');
    ReadyValidEgressAttachmentPolicy<LogicType>().attach(
      downstream: _downstream,
      offerValid: core.valid,
      payload: core.selectedData,
      transfer: transfer,
    );
    service <= transfer;
    if (completionAction != null) {
      completionAction <= localComplete! & transfer;
    }
    for (var index = 0; index < inputCount; index++) {
      headPayloads[index] <= fifos[index].output;
      dequeue[index] <= core.grant[index] & transfer;
    }
    grant <= core.grant;
    candidate <= core.candidate;
    selection <= core.selection;
    acceptedGrant <= core.acceptedGrant;
    completedGrant <= core.completedGrant;
    locked <= core.locked;
    overflow <= overflowBits.rconcat();
  }
}

/// Round-robin credited-input ReadyValid-output mux.
/// {@category Flow Control}
class CreditToReadyValidRoundRobinMux<LogicType extends Logic>
    extends CreditToReadyValidPolicyMux<LogicType> {
  /// Creates a fair mixed-protocol mux.
  CreditToReadyValidRoundRobinMux({
    required super.clk,
    required super.reset,
    required super.upstreams,
    required super.downstream,
    super.inputDepth,
    super.inputDepths,
    super.name = 'credit_to_ready_valid_round_robin_mux',
  }) : super(
          policy: roundRobinArbitrationPolicy,
          retentionPolicy: ArbitrationRetentionPolicy.holdUntilAccepted,
        );
}

/// Unbuffered ReadyValid inputs feeding a credited policy mux.
/// {@category Flow Control}
class ReadyValidToCreditPolicyMux<LogicType extends Logic> extends Module {
  /// Number of inputs.
  final int inputCount;

  /// Arbitration policy.
  final ArbitrationPolicy policy;

  /// Resolved downstream contract.
  final ResolvedCreditContract downstreamContract;

  late final List<ReadyValidInterface<LogicType>> _upstreams;
  late final CreditInterface<LogicType> _downstream;

  /// Active grant.
  Logic get grant => output('grant');

  /// Policy candidate.
  Logic get candidate => output('candidate');

  /// Retained or current selection.
  Logic get selection => output('selection');

  /// Accepted grant.
  Logic get acceptedGrant => output('acceptedGrant');

  /// Policy completion grant.
  Logic get completedGrant => output('completedGrant');

  /// High while ownership is retained.
  Logic get locked => output('locked');

  /// Current downstream credits.
  Logic get downstreamCredits => output('downstreamCredits');

  /// Invalid downstream return.
  Logic get downstreamCreditOverflow => output('downstreamCreditOverflow');

  /// Creates an unbuffered ReadyValid-input credited-output policy mux.
  ReadyValidToCreditPolicyMux({
    required Logic clk,
    required Logic reset,
    required List<ReadyValidInterface<LogicType>> upstreams,
    required CreditInterface<LogicType> downstream,
    required this.policy,
    int? initialDownstreamCredits,
    int? maximumDownstreamCredits,
    CreditSameCyclePolicy? sameCyclePolicy,
    ArbitrationAdvanceMode advanceMode = ArbitrationAdvanceMode.onAccepted,
    ArbitrationRetentionPolicy retentionPolicy =
        ArbitrationRetentionPolicy.none,
    List<Logic> policyInputs = const [],
    Logic? complete,
    Logic? captureOwner,
    Logic? releaseOwner,
    String name = 'ready_valid_to_credit_policy_mux',
    String? definitionName,
  })  : inputCount = _requireReadyValidInputs(upstreams),
        downstreamContract = _resolveCreditOutput(
          downstream: downstream,
          initialCredits: initialDownstreamCredits,
          maximumCredits: maximumDownstreamCredits,
          sameCyclePolicy: sameCyclePolicy,
          name: name,
        ),
        super(
          definitionName: definitionName ??
              'ReadyValidToCreditPolicyMux_policy_mux_core_'
                  'N${upstreams.length}_P${policy.identity}_'
                  'A${advanceMode.name}_R${retentionPolicy.name}_'
                  '${_resolveCreditOutput(
                downstream: downstream,
                initialCredits: initialDownstreamCredits,
                maximumCredits: maximumDownstreamCredits,
                sameCyclePolicy: sameCyclePolicy,
                name: name,
              ).configurationIdentity}_'
                  'I${_policyInputId(policyInputs)}_'
                  'W${upstreams.first.data.width}_'
                  '${payloadShapesIdentity([
                    ...upstreams.map((port) => port.data),
                    downstream.data
                  ])}',
          name: name,
        ) {
    if (advanceMode == ArbitrationAdvanceMode.onGrant) {
      throw ArgumentError('onGrant cannot represent credited emission.');
    }
    if (!rohdPayloadsCompatible(
        [...upstreams.map((port) => port.data), downstream.data],
        ignoreConstantNames: true)) {
      throw ArgumentError('Mux payload shapes must be compatible.');
    }
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    for (var index = 0; index < upstreams.length; index++) {
      upstreams[index].requireProviderComposableWith(
        ReadyValidContract.validThenReady,
        consumerName: '$name upstream $index',
      );
    }
    _upstreams = UnmodifiableListView([
      for (var index = 0; index < inputCount; index++)
        addPairInterface(
          upstreams[index],
          PairRole.consumer,
          uniquify: (original) => 'upstream_${index}_$original',
        ),
    ]);
    _downstream = addPairInterface(
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    addOutput('grant', width: inputCount);
    addOutput('candidate', width: inputCount);
    addOutput('selection', width: inputCount);
    addOutput('acceptedGrant', width: inputCount);
    addOutput('completedGrant', width: inputCount);
    addOutput('locked');
    addOutput(
      'downstreamCredits',
      width: (downstreamContract.maximumCredits + 1).log2Ceil,
    );
    addOutput('downstreamCreditOverflow');
    final localPolicyInputs = [
      for (var index = 0; index < policyInputs.length; index++)
        addInput(
          'policyInput_$index',
          policyInputs[index],
          width: policyInputs[index].width,
        ),
    ];
    final localComplete =
        complete == null ? null : addInput('complete', complete);
    final localCapture =
        captureOwner == null ? null : addInput('captureOwner', captureOwner);
    final localRelease =
        releaseOwner == null ? null : addInput('releaseOwner', releaseOwner);
    final service = Logic(name: '${name}_service');
    final payloads = [
      for (final upstream in _upstreams) upstream.data.cloneTyped(),
    ];
    final core = PolicyMuxCoreFunctor<LogicType>(
      inputCount: inputCount,
      policy: policy,
      advanceMode: advanceMode,
      retentionPolicy: retentionPolicy,
      policyInputWidths: localPolicyInputs.map((input) => input.width).toList(),
    ).construct(
      PolicyMuxCoreRequest(
        clk: localClk,
        reset: localReset,
        payloads: payloads,
        requests: _upstreams.map((upstream) => upstream.valid).toList(),
        service: service,
        policyInputs: localPolicyInputs,
        complete: localComplete == null ? null : localComplete & service,
        captureOwner: localCapture,
        releaseOwner: localRelease,
      ),
      name: '${name}_core',
    );
    for (var index = 0; index < inputCount; index++) {
      payloads[index] <= _upstreams[index].data;
    }
    final emit = Logic(name: '${name}_emit');
    final egress =
        CreditEgressAttachmentPolicy<LogicType>(contract: downstreamContract)
            .attach(
      clk: localClk,
      reset: localReset,
      downstream: _downstream,
      offerValid: core.valid,
      payload: core.selectedData,
      emit: emit,
      name: '${name}_egress',
    );
    service <= emit;
    for (var index = 0; index < inputCount; index++) {
      _upstreams[index].ready <= core.grant[index] & emit;
    }
    grant <= core.grant;
    candidate <= core.candidate;
    selection <= core.selection;
    acceptedGrant <= core.acceptedGrant;
    completedGrant <= core.completedGrant;
    locked <= core.locked;
    downstreamCredits <= egress.counter.count;
    downstreamCreditOverflow <= egress.counter.overflow;
  }
}

/// Round-robin ReadyValid-input credited-output mux.
/// {@category Flow Control}
class ReadyValidToCreditRoundRobinMux<LogicType extends Logic>
    extends ReadyValidToCreditPolicyMux<LogicType> {
  /// Creates a fair mixed-protocol mux.
  ReadyValidToCreditRoundRobinMux({
    required super.clk,
    required super.reset,
    required super.upstreams,
    required super.downstream,
    super.initialDownstreamCredits,
    super.maximumDownstreamCredits,
    super.sameCyclePolicy,
    super.name = 'ready_valid_to_credit_round_robin_mux',
  }) : super(policy: roundRobinArbitrationPolicy);
}
