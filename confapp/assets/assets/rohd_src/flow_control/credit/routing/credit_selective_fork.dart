// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_selective_fork.dart
// Credited one-to-N selective fan-out.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/control/selective_fork_core.dart';
import 'package:rohd_hcl/src/flow_control/credit/accounting/credit_counter.dart';
import 'package:rohd_hcl/src/flow_control/credit/accounting/credit_same_cycle_policy.dart';
import 'package:rohd_hcl/src/flow_control/credit/control/credit_admission_calculation.dart';
import 'package:rohd_hcl/src/flow_control/credit/transport/credit_interface.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

class _CreditSelectiveForkConfiguration {
  final List<ResolvedCreditContract> downstreamContracts;

  const _CreditSelectiveForkConfiguration({required this.downstreamContracts});
}

/// A one-slot credited selective fork with independent output credits.
///
/// The input contract must advertise exactly one credit. Atomic eligibility
/// allows the credit returned by a final completion to fund a replacement on
/// the same edge; debit-then-return intentionally waits until the next cycle.
/// Every selected output is emitted once when that output has a legal credit.
/// The upstream credit is returned only after all selected outputs complete.
/// An all-zero selection is consumed and returns capacity without occupying
/// the core. Its return is deferred by one cycle so input `valid` never has a
/// combinational path back to input `creditReturn`.
///
/// Atomic output contracts allow a same-cycle `creditReturn` to fund emission.
/// Independently reset or external links still require runtime reprovisioning.
/// {@category Flow Control}
class CreditSelectiveFork<LogicType extends Logic> extends Module {
  /// Number of independently credited outputs.
  final int outputCount;

  /// Reset credit balance for each output.
  final List<int> initialDownstreamCredits;

  /// Maximum credit balance for each output.
  final List<int> maximumDownstreamCredits;

  /// Same-cycle policy for each output.
  final List<CreditSameCyclePolicy> downstreamSameCyclePolicies;

  late final CreditInterface<LogicType> _upstream;
  late final List<CreditInterface<LogicType>> _downstreams;
  late final List<Logic> _downstreamCredits;

  /// High when a new input can be accepted.
  Logic get canLoad => output('canLoad');

  /// High while at least one selected output remains.
  Logic get occupied => output('occupied');

  /// Selected outputs still awaiting emission.
  Logic get remaining => output('remaining');

  /// Outputs presenting an emission in the current cycle.
  Logic get emitted => output('emitted');

  /// High for an input transfer presented without one-slot capacity.
  Logic get overflow => output('overflow');

  /// One invalid-return bit per output credit counter.
  Logic get downstreamCreditOverflow => output('downstreamCreditOverflow');

  /// Individual output credit-count ports.
  List<Logic> get downstreamCredits => UnmodifiableListView(_downstreamCredits);

  /// Creates an independently credited selective fork.
  factory CreditSelectiveFork({
    required Logic clk,
    required Logic reset,
    required CreditInterface<LogicType> upstream,
    required List<CreditInterface<LogicType>> downstreams,
    required Logic selection,
    List<int>? initialDownstreamCredits,
    List<int>? maximumDownstreamCredits,
    List<CreditSameCyclePolicy>? downstreamSameCyclePolicies,
    CreditSameCyclePolicy? sameCyclePolicy,
    String name = 'credit_selective_fork',
  }) {
    final configuration = _resolveConfiguration(
      upstream: upstream,
      downstreams: downstreams,
      selection: selection,
      initialDownstreamCredits: initialDownstreamCredits,
      maximumDownstreamCredits: maximumDownstreamCredits,
      downstreamSameCyclePolicies: downstreamSameCyclePolicies,
      sameCyclePolicy: sameCyclePolicy,
      name: name,
    );
    return CreditSelectiveFork<LogicType>._resolved(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstreams: downstreams,
      selection: selection,
      configuration: configuration,
      name: name,
    );
  }

  CreditSelectiveFork._resolved({
    required Logic clk,
    required Logic reset,
    required CreditInterface<LogicType> upstream,
    required List<CreditInterface<LogicType>> downstreams,
    required Logic selection,
    required _CreditSelectiveForkConfiguration configuration,
    required String name,
  })  : outputCount = downstreams.length,
        initialDownstreamCredits = List<int>.unmodifiable(
          configuration.downstreamContracts.map(
            (contract) => contract.initialCredits,
          ),
        ),
        maximumDownstreamCredits = List<int>.unmodifiable(
          configuration.downstreamContracts.map(
            (contract) => contract.maximumCredits,
          ),
        ),
        downstreamSameCyclePolicies = List<CreditSameCyclePolicy>.unmodifiable(
          configuration.downstreamContracts.map(
            (contract) => contract.sameCyclePolicy,
          ),
        ),
        super(
          definitionName: 'CreditSelectiveFork_selective_fork_core_'
              'N${downstreams.length}_'
              'C${_contractIdentity(configuration.downstreamContracts)}_'
              'W${upstream.data.width}_${payloadShapesIdentity([
                upstream.data,
                ...downstreams.map((port) => port.data)
              ])}',
          name: name,
        ) {
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    _upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    _downstreams = UnmodifiableListView([
      for (var index = 0; index < outputCount; index++)
        addPairInterface(
          downstreams[index],
          PairRole.provider,
          uniquify: (original) => 'downstream_${index}_$original',
        ),
    ]);
    final localSelection = addInput('selection', selection, width: outputCount);
    addOutput('canLoad');
    addOutput('occupied');
    addOutput('remaining', width: outputCount);
    addOutput('emitted', width: outputCount);
    addOutput('overflow');
    addOutput('downstreamCreditOverflow', width: outputCount);
    _downstreamCredits = [
      for (var index = 0; index < outputCount; index++)
        addOutput(
          'downstreamCredits_$index',
          width: (maximumDownstreamCredits[index] + 1).log2Ceil,
        ),
    ];

    final load = Logic(name: '${name}_load');
    final advance = Logic(name: '${name}_advance', width: outputCount);
    final emittedBits = [
      for (var index = 0; index < outputCount; index++)
        Logic(name: '${name}_emitted_$index'),
    ];
    final creditOverflowBits = [
      for (var index = 0; index < outputCount; index++)
        Logic(name: '${name}_credit_overflow_$index'),
    ];
    final payload = _clonePayload(_upstream.data);
    final coreFunctor = SelectiveForkCoreFunctor<LogicType>(
      outputCount: outputCount,
    );
    final binding = coreFunctor.construct(
      SelectiveForkCoreRequest<LogicType>(
        clk: localClk,
        reset: localReset,
        payload: payload,
        selection: localSelection,
        load: load,
        advance: advance,
      ),
      name: '${name}_core',
    );

    final counters = [
      for (var index = 0; index < outputCount; index++)
        CreditCounter(
          clk: localClk,
          reset: localReset,
          debit: emittedBits[index],
          creditReturn: _downstreams[index].creditReturn,
          maximumCredits: maximumDownstreamCredits[index],
          initialCredits: initialDownstreamCredits[index],
          sameCyclePolicy: downstreamSameCyclePolicies[index],
          name: '${name}_credit_counter_$index',
        ),
    ];
    final emissionEligible = [
      for (var index = 0; index < outputCount; index++)
        creditRequirementIsMet(
          currentCredits: counters[index].count,
          requirement: Const(1),
          returnsThisCycle: _downstreams[index].creditReturn,
          maximumCredits: maximumDownstreamCredits[index],
          sameCyclePolicy: downstreamSameCyclePolicies[index],
          name: '${name}_emission_eligible_$index',
        ),
    ];

    payload <= _upstream.data;
    load <= _upstream.valid & binding.canLoad;
    for (var index = 0; index < outputCount; index++) {
      emittedBits[index] <=
          binding.outputValidMask[index] & emissionEligible[index];
      _downstreams[index].valid <= emittedBits[index];
      _downstreams[index].data <= binding.retainedPayload;
      _downstreamCredits[index] <= counters[index].count;
      creditOverflowBits[index] <= counters[index].overflow;
    }
    advance <= emittedBits.rconcat();
    final remainingAfterEmissions = (binding.remaining & ~advance).named(
      '${name}_remaining_after_emissions',
    );
    final finalRelease = (binding.occupied &
            binding.remaining.or() &
            ~remainingAfterEmissions.or())
        .named('${name}_final_release');
    final emptySelectionRelease = (binding.loadAccepted & ~localSelection.or())
        .named('${name}_empty_selection_release');
    final pendingUpstreamReturn = Logic(
      name: '${name}_pending_upstream_return',
    );
    final upstreamReturn = (pendingUpstreamReturn | finalRelease).named(
      '${name}_upstream_return',
    );
    final nextPendingUpstreamReturn =
        (emptySelectionRelease | (pendingUpstreamReturn & finalRelease))
            .named('${name}_next_pending_upstream_return');
    _upstream.creditReturn <= upstreamReturn;
    Sequential(
      localClk,
      reset: localReset,
      resetValues: {pendingUpstreamReturn: 0},
      [pendingUpstreamReturn < nextPendingUpstreamReturn],
    );

    canLoad <= binding.canLoad;
    occupied <= binding.occupied;
    remaining <= binding.remaining;
    emitted <= advance;
    overflow <= _upstream.valid & ~binding.canLoad;
    downstreamCreditOverflow <= creditOverflowBits.rconcat();
  }

  static _CreditSelectiveForkConfiguration
      _resolveConfiguration<LogicType extends Logic>({
    required CreditInterface<LogicType> upstream,
    required List<CreditInterface<LogicType>> downstreams,
    required Logic selection,
    required List<int>? initialDownstreamCredits,
    required List<int>? maximumDownstreamCredits,
    required List<CreditSameCyclePolicy>? downstreamSameCyclePolicies,
    required CreditSameCyclePolicy? sameCyclePolicy,
    required String name,
  }) {
    if (downstreams.isEmpty) {
      throw ArgumentError.value(
        downstreams,
        'downstreams',
        'Must not be empty.',
      );
    }
    if (selection.width != downstreams.length) {
      throw ArgumentError.value(
        selection,
        'selection',
        'Must have one bit per downstream.',
      );
    }
    if (downstreams.any(
      (downstream) => !rohdPayloadsCompatible([upstream.data, downstream.data],
          ignoreConstantNames: true),
    )) {
      throw ArgumentError.value(
        downstreams,
        'downstreams',
        'Every payload must be compatible with the upstream payload.',
      );
    }
    if (!upstream.contract.isSpecified) {
      throw ArgumentError(
        '$name upstream must advertise its one-slot provisioning through '
        'CreditContract.',
      );
    }
    upstream.contract.requireConfiguration(
      initialCredits: 1,
      maximumCredits: 1,
      context: '$name upstream',
    );
    for (final entry in {
      'initialDownstreamCredits': initialDownstreamCredits,
      'maximumDownstreamCredits': maximumDownstreamCredits,
      'downstreamSameCyclePolicies': downstreamSameCyclePolicies,
    }.entries) {
      if (entry.value != null && entry.value!.length != downstreams.length) {
        throw ArgumentError.value(
          entry.value,
          entry.key,
          'Must provide one value per downstream.',
        );
      }
    }
    if (sameCyclePolicy != null && downstreamSameCyclePolicies != null) {
      throw ArgumentError(
        'Specify either sameCyclePolicy or downstreamSameCyclePolicies, '
        'not both.',
      );
    }
    final contracts = [
      for (var index = 0; index < downstreams.length; index++)
        downstreams[index].contract.resolve(
              context: '$name downstream $index',
              initialCredits: initialDownstreamCredits?[index],
              maximumCredits: maximumDownstreamCredits?[index],
              sameCyclePolicy:
                  downstreamSameCyclePolicies?[index] ?? sameCyclePolicy,
            ),
    ];
    return _CreditSelectiveForkConfiguration(
      downstreamContracts: List<ResolvedCreditContract>.unmodifiable(contracts),
    );
  }

  static String _contractIdentity(List<ResolvedCreditContract> contracts) =>
      contracts.map((contract) => contract.configurationIdentity).join('__');

  static LogicType _clonePayload<LogicType extends Logic>(LogicType payload) =>
      payload.cloneTyped();
}
