// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_policy_mux.dart
// Buffered credited N-to-1 policy muxes.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/arbitration/arbitration_policy.dart';
import 'package:rohd_hcl/src/flow_control/arbitration/policy_arbiter.dart';
import 'package:rohd_hcl/src/flow_control/control/fifo_core_functor.dart';
import 'package:rohd_hcl/src/flow_control/control/policy_mux_core.dart';
import 'package:rohd_hcl/src/flow_control/credit/accounting/credit_counter.dart';
import 'package:rohd_hcl/src/flow_control/credit/accounting/credit_same_cycle_policy.dart';
import 'package:rohd_hcl/src/flow_control/credit/control/credit_admission_calculation.dart';
import 'package:rohd_hcl/src/flow_control/credit/transport/credit_interface.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

class _CreditPolicyMuxConfiguration {
  final List<int> inputDepths;
  final ResolvedCreditContract downstream;

  const _CreditPolicyMuxConfiguration({
    required this.inputDepths,
    required this.downstream,
  });
}

/// A buffered credited N-to-1 mux with injected arbitration policy.
///
/// Every input owns an independent FIFO whose advertised credit capacity
/// matches its configured depth. Credited inputs cannot be backpressured, so a
/// transfer presented without space asserts the corresponding [overflow] bit
/// and is not retained.
///
/// Arbitration service and policy advancement occur only on an actual
/// downstream emission. With an atomic downstream contract, a legal
/// `creditReturn` may fund that emission on the same edge. Independently reset
/// or external links still require runtime credit reprovisioning.
/// [ArbitrationAdvanceMode.onGrant] is rejected because a buffered grant may
/// remain selected while downstream credits are unavailable.
/// {@category Flow Control}
class CreditPolicyMux<LogicType extends Logic> extends Module {
  /// Number of credited input channels.
  final int inputCount;

  /// Storage capacity provisioned for each input channel.
  final List<int> inputDepths;

  /// Arbitration selection algorithm.
  final ArbitrationPolicy policy;

  /// Event used to advance arbitration policy state.
  final ArbitrationAdvanceMode advanceMode;

  /// Ownership-retention behavior.
  final ArbitrationRetentionPolicy retentionPolicy;

  /// Downstream balance restored by reset.
  final int initialDownstreamCredits;

  /// Maximum tracked downstream balance.
  final int maximumDownstreamCredits;

  /// Downstream same-cycle debit/return eligibility.
  final CreditSameCyclePolicy sameCyclePolicy;

  late final List<CreditInterface<LogicType>> _upstreams;
  late final CreditInterface<LogicType> _downstream;
  late final List<Logic> _occupancies;

  /// One-hot candidate proposed by [policy].
  Logic get candidate => output('candidate');

  /// One-hot retained or current owner.
  Logic get selection => output('selection');

  /// Active one-hot grant.
  Logic get grant => output('grant');

  /// One grant bit per input.
  List<Logic> get grants => grant.elements;

  /// One-hot accepted grant for an emitted output.
  Logic get acceptedGrant => output('acceptedGrant');

  /// One-hot policy completion.
  Logic get completedGrant => output('completedGrant');

  /// High while an owner is retained.
  Logic get locked => output('locked');

  /// One overflow bit per input.
  Logic get overflow => output('overflow');

  /// Individual overflow bits.
  List<Logic> get overflows => overflow.elements;

  /// One full bit per input FIFO.
  Logic get full => output('full');

  /// One empty bit per input FIFO.
  Logic get empty => output('empty');

  /// Per-input occupancy output ports.
  List<Logic> get occupancies => UnmodifiableListView(_occupancies);

  /// Current downstream credit balance.
  Logic get downstreamCredits => output('downstreamCredits');

  /// High for an invalid downstream return above maximum balance.
  Logic get downstreamCreditOverflow => output('downstreamCreditOverflow');

  /// Creates a buffered credited policy mux.
  factory CreditPolicyMux({
    required Logic clk,
    required Logic reset,
    required List<CreditInterface<LogicType>> upstreams,
    required CreditInterface<LogicType> downstream,
    required ArbitrationPolicy policy,
    int? inputDepth,
    List<int>? inputDepths,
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
    String name = 'credit_policy_mux',
    String? definitionName,
  }) {
    if (advanceMode == ArbitrationAdvanceMode.onGrant) {
      throw ArgumentError.value(
        advanceMode,
        'advanceMode',
        'Credited arbitration may advance only on an emitted transfer.',
      );
    }
    final configuration = _resolveConfiguration(
      upstreams: upstreams,
      downstream: downstream,
      inputDepth: inputDepth,
      inputDepths: inputDepths,
      initialDownstreamCredits: initialDownstreamCredits,
      maximumDownstreamCredits: maximumDownstreamCredits,
      sameCyclePolicy: sameCyclePolicy,
      name: name,
    );
    return CreditPolicyMux<LogicType>._resolved(
      clk: clk,
      reset: reset,
      upstreams: upstreams,
      downstream: downstream,
      policy: policy,
      configuration: configuration,
      advanceMode: advanceMode,
      retentionPolicy: retentionPolicy,
      policyInputs: policyInputs,
      complete: complete,
      captureOwner: captureOwner,
      releaseOwner: releaseOwner,
      name: name,
      definitionName: definitionName,
    );
  }

  CreditPolicyMux._resolved({
    required Logic clk,
    required Logic reset,
    required List<CreditInterface<LogicType>> upstreams,
    required CreditInterface<LogicType> downstream,
    required this.policy,
    required _CreditPolicyMuxConfiguration configuration,
    required this.advanceMode,
    required this.retentionPolicy,
    required List<Logic> policyInputs,
    required Logic? complete,
    required Logic? captureOwner,
    required Logic? releaseOwner,
    required String name,
    required String? definitionName,
  })  : inputCount = upstreams.length,
        inputDepths = configuration.inputDepths,
        initialDownstreamCredits = configuration.downstream.initialCredits,
        maximumDownstreamCredits = configuration.downstream.maximumCredits,
        sameCyclePolicy = configuration.downstream.sameCyclePolicy,
        super(
          definitionName: definitionName ??
              'CreditPolicyMux_policy_mux_core_'
                  'N${upstreams.length}_'
                  'D${configuration.inputDepths.join('_')}_'
                  'P${policy.identity}_A${advanceMode.name}_'
                  'R${retentionPolicy.name}_'
                  '${configuration.downstream.configurationIdentity}_'
                  'I${_policyInputIdentity(policyInputs)}_'
                  'W${upstreams.first.data.width}_'
                  '${payloadShapesIdentity([
                    ...upstreams.map((port) => port.data),
                    downstream.data
                  ])}',
          name: name,
        ) {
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

    addOutput('candidate', width: inputCount);
    addOutput('selection', width: inputCount);
    addOutput('grant', width: inputCount);
    addOutput('acceptedGrant', width: inputCount);
    addOutput('completedGrant', width: inputCount);
    addOutput('locked');
    addOutput('overflow', width: inputCount);
    addOutput('full', width: inputCount);
    addOutput('empty', width: inputCount);
    _occupancies = [
      for (var index = 0; index < inputCount; index++)
        addOutput('occupancy_$index', width: (inputDepths[index] + 1).log2Ceil),
    ];
    addOutput(
      'downstreamCredits',
      width: (maximumDownstreamCredits + 1).log2Ceil,
    );
    addOutput('downstreamCreditOverflow');

    final enqueue = [
      for (var index = 0; index < inputCount; index++)
        Logic(name: '${name}_enqueue_$index'),
    ];
    final dequeue = [
      for (var index = 0; index < inputCount; index++)
        Logic(name: '${name}_dequeue_$index'),
    ];
    final fifoPayloads = [
      for (var index = 0; index < inputCount; index++)
        _clonePayload(_upstreams[index].data),
    ];
    final fifoBindings = [
      for (var index = 0; index < inputCount; index++)
        FifoCoreFunctor<LogicType>(
          depth: inputDepths[index],
          generateOccupancy: true,
        ).construct(
          FifoCoreRequest<LogicType>(
            clk: localClk,
            reset: localReset,
            enqueue: enqueue[index],
            dequeue: dequeue[index],
            payload: fifoPayloads[index],
            requirements: const FifoCoreRequirements(fullReplacement: true),
          ),
          name: '${name}_input_fifo_$index',
        ),
    ];

    final emit = Logic(name: '${name}_emit');
    final service = Logic(name: '${name}_service');
    final creditCounter = CreditCounter(
      clk: localClk,
      reset: localReset,
      debit: emit,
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
    final requests = [
      for (var index = 0; index < inputCount; index++)
        Logic(name: '${name}_request_$index'),
    ];
    final headPayloads = [
      for (var index = 0; index < inputCount; index++)
        _clonePayload(_upstreams[index].data),
    ];
    final overflowStatus = [
      for (var index = 0; index < inputCount; index++)
        Logic(name: '${name}_overflow_$index'),
    ];
    final fullStatus = [
      for (var index = 0; index < inputCount; index++)
        Logic(name: '${name}_full_$index'),
    ];
    final emptyStatus = [
      for (var index = 0; index < inputCount; index++)
        Logic(name: '${name}_empty_$index'),
    ];
    final completionAction =
        localComplete == null ? null : Logic(name: '${name}_completion_action');
    final captureAction =
        localCapture == null ? null : Logic(name: '${name}_capture_action');
    final releaseAction =
        localRelease == null ? null : Logic(name: '${name}_release_action');
    final coreFunctor = PolicyMuxCoreFunctor<LogicType>(
      inputCount: inputCount,
      policy: policy,
      advanceMode: advanceMode,
      retentionPolicy: retentionPolicy,
      policyInputWidths: localPolicyInputs.map((input) => input.width).toList(),
    );
    final binding = coreFunctor.construct(
      PolicyMuxCoreRequest<LogicType>(
        clk: localClk,
        reset: localReset,
        payloads: headPayloads,
        requests: requests,
        service: service,
        policyInputs: localPolicyInputs,
        complete: completionAction,
        captureOwner: captureAction,
        releaseOwner: releaseAction,
      ),
      name: '${name}_core',
    );

    for (var index = 0; index < inputCount; index++) {
      final inputCanEnqueue = fifoBindings[index].canEnqueue;
      fifoPayloads[index] <= _upstreams[index].data;
      enqueue[index] <= _upstreams[index].valid & inputCanEnqueue;
      _upstreams[index].creditReturn <= fifoBindings[index].slotReleased;
      requests[index] <= fifoBindings[index].outputValid;
      headPayloads[index] <= fifoBindings[index].output;
      dequeue[index] <= binding.grant[index] & emit;
      _occupancies[index] <= fifoBindings[index].occupancy!;
      overflowStatus[index] <= _upstreams[index].valid & ~inputCanEnqueue;
      fullStatus[index] <= fifoBindings[index].full;
      emptyStatus[index] <= fifoBindings[index].empty;
    }
    emit <= binding.valid & emissionEligible;
    service <= emit;
    if (completionAction != null) {
      completionAction <= localComplete! & emit;
    }
    if (captureAction != null) {
      captureAction <= localCapture!;
    }
    if (releaseAction != null) {
      releaseAction <= localRelease!;
    }

    _downstream.valid <= emit;
    _downstream.data <= binding.selectedData;
    candidate <= binding.candidate;
    selection <= binding.selection;
    grant <= binding.grant;
    acceptedGrant <= binding.acceptedGrant;
    completedGrant <= binding.completedGrant;
    locked <= binding.locked;
    overflow <= overflowStatus.rconcat();
    full <= fullStatus.rconcat();
    empty <= emptyStatus.rconcat();
    downstreamCredits <= creditCounter.count;
    downstreamCreditOverflow <= creditCounter.overflow;
  }

  static _CreditPolicyMuxConfiguration
      _resolveConfiguration<LogicType extends Logic>({
    required List<CreditInterface<LogicType>> upstreams,
    required CreditInterface<LogicType> downstream,
    required int? inputDepth,
    required List<int>? inputDepths,
    required int? initialDownstreamCredits,
    required int? maximumDownstreamCredits,
    required CreditSameCyclePolicy? sameCyclePolicy,
    required String name,
  }) {
    if (upstreams.isEmpty) {
      throw ArgumentError.value(upstreams, 'upstreams', 'Must not be empty.');
    }
    if (inputDepth != null && inputDepths != null) {
      throw ArgumentError(
        'Specify either inputDepth or inputDepths, not both.',
      );
    }
    final resolvedDepths = List<int>.unmodifiable(
      inputDepths ?? List<int>.filled(upstreams.length, inputDepth ?? 1),
    );
    if (resolvedDepths.length != upstreams.length) {
      throw ArgumentError.value(
        inputDepths,
        'inputDepths',
        'Must provide one depth per upstream.',
      );
    }
    if (resolvedDepths.any((depth) => depth < 1)) {
      throw ArgumentError.value(
        resolvedDepths,
        'inputDepths',
        'Every input depth must be positive.',
      );
    }
    if (!rohdPayloadsCompatible(
        [...upstreams.map((port) => port.data), downstream.data],
        ignoreConstantNames: true)) {
      throw ArgumentError.value(
        upstreams,
        'upstreams',
        'Payloads must have compatible declared shapes and widths.',
      );
    }
    for (var index = 0; index < upstreams.length; index++) {
      if (!upstreams[index].contract.isSpecified) {
        throw ArgumentError(
          '$name upstream $index must advertise its FIFO provisioning '
          'through CreditContract.',
        );
      }
      upstreams[index].contract.requireConfiguration(
            initialCredits: resolvedDepths[index],
            maximumCredits: resolvedDepths[index],
            context: '$name upstream $index',
          );
    }
    final resolvedDownstream = downstream.contract.resolve(
      context: '$name downstream',
      initialCredits: initialDownstreamCredits,
      maximumCredits: maximumDownstreamCredits,
      sameCyclePolicy: sameCyclePolicy,
    );
    return _CreditPolicyMuxConfiguration(
      inputDepths: resolvedDepths,
      downstream: resolvedDownstream,
    );
  }

  static LogicType _clonePayload<LogicType extends Logic>(LogicType payload) =>
      payload.cloneTyped();

  static String _policyInputIdentity(List<Logic> policyInputs) =>
      policyInputs.isEmpty
          ? 'none'
          : policyInputs.map((input) => input.width).join('_');
}

/// A buffered fair credited mux that advances only on emitted transfers.
/// {@category Flow Control}
class CreditRoundRobinMux<LogicType extends Logic>
    extends CreditPolicyMux<LogicType> {
  /// Creates a transfer-gated round-robin credited mux.
  factory CreditRoundRobinMux({
    required Logic clk,
    required Logic reset,
    required List<CreditInterface<LogicType>> upstreams,
    required CreditInterface<LogicType> downstream,
    int? inputDepth,
    List<int>? inputDepths,
    int? initialDownstreamCredits,
    int? maximumDownstreamCredits,
    CreditSameCyclePolicy? sameCyclePolicy,
    String name = 'credit_round_robin_mux',
  }) {
    final configuration = CreditPolicyMux._resolveConfiguration(
      upstreams: upstreams,
      downstream: downstream,
      inputDepth: inputDepth,
      inputDepths: inputDepths,
      initialDownstreamCredits: initialDownstreamCredits,
      maximumDownstreamCredits: maximumDownstreamCredits,
      sameCyclePolicy: sameCyclePolicy,
      name: name,
    );
    return CreditRoundRobinMux<LogicType>._resolved(
      clk: clk,
      reset: reset,
      upstreams: upstreams,
      downstream: downstream,
      configuration: configuration,
      name: name,
    );
  }

  CreditRoundRobinMux._resolved({
    required super.clk,
    required super.reset,
    required super.upstreams,
    required super.downstream,
    required super.configuration,
    required super.name,
  }) : super._resolved(
          policy: roundRobinArbitrationPolicy,
          advanceMode: ArbitrationAdvanceMode.onAccepted,
          retentionPolicy: ArbitrationRetentionPolicy.none,
          policyInputs: const [],
          complete: null,
          captureOwner: null,
          releaseOwner: null,
          definitionName: 'CreditRoundRobinMux_policy_mux_core_'
              'N${upstreams.length}_'
              'D${configuration.inputDepths.join('_')}_'
              '${configuration.downstream.configurationIdentity}_'
              'W${upstreams.first.data.width}_'
              '${payloadShapesIdentity([
                ...upstreams.map((port) => port.data),
                downstream.data
              ])}',
        );
}
