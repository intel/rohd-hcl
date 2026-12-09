// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// mixed_selective_fork.dart
// Mixed-protocol one-to-N selective fan-out.
//
// 2026 October 10
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/control/selective_fork_core.dart';
import 'package:rohd_hcl/src/flow_control/credit/accounting/credit_same_cycle_policy.dart';
import 'package:rohd_hcl/src/flow_control/credit/transport/credit_interface.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

List<ResolvedCreditContract> _resolveOutputContracts<LogicType extends Logic>({
  required ReadyValidInterface<LogicType> upstream,
  required List<CreditInterface<LogicType>> downstreams,
  required Logic selection,
  required List<int>? initialCredits,
  required List<int>? maximumCredits,
  required List<CreditSameCyclePolicy>? policies,
  required CreditSameCyclePolicy? commonPolicy,
  required String name,
}) {
  if (downstreams.isEmpty || selection.width != downstreams.length) {
    throw ArgumentError('Selection must match non-empty downstreams.');
  }
  if (downstreams.any(
    (downstream) => !rohdPayloadsCompatible([upstream.data, downstream.data],
        ignoreConstantNames: true),
  )) {
    throw ArgumentError('Payload shapes must be compatible.');
  }
  for (final values in [initialCredits, maximumCredits, policies]) {
    if (values != null && values.length != downstreams.length) {
      throw ArgumentError('Provide one output setting per downstream.');
    }
  }
  if (commonPolicy != null && policies != null) {
    throw ArgumentError('Specify common or per-output policy, not both.');
  }
  return List.unmodifiable([
    for (var index = 0; index < downstreams.length; index++)
      downstreams[index].contract.resolve(
            context: '$name downstream $index',
            initialCredits: initialCredits?[index],
            maximumCredits: maximumCredits?[index],
            sameCyclePolicy: policies?[index] ?? commonPolicy,
          ),
  ]);
}

String _outputContractIdentity<LogicType extends Logic>({
  required ReadyValidInterface<LogicType> upstream,
  required List<CreditInterface<LogicType>> downstreams,
  required Logic selection,
  required List<int>? initialCredits,
  required List<int>? maximumCredits,
  required List<CreditSameCyclePolicy>? policies,
  required CreditSameCyclePolicy? commonPolicy,
  required String name,
}) =>
    _resolveOutputContracts(
      upstream: upstream,
      downstreams: downstreams,
      selection: selection,
      initialCredits: initialCredits,
      maximumCredits: maximumCredits,
      policies: policies,
      commonPolicy: commonPolicy,
      name: name,
    ).map((contract) => contract.configurationIdentity).join('__');

/// One credited input selectively delivered to ReadyValid outputs.
/// {@category Flow Control}
class CreditToReadyValidSelectiveFork<LogicType extends Logic> extends Module {
  /// Number of outputs.
  final int outputCount;

  late final CreditInterface<LogicType> _upstream;
  late final List<ReadyValidInterface<LogicType>> _downstreams;

  /// High while selected outputs remain.
  Logic get occupied => output('occupied');

  /// Input protocol overflow.
  Logic get overflow => output('overflow');

  /// Creates a credited-input ReadyValid-output selective fork.
  CreditToReadyValidSelectiveFork({
    required Logic clk,
    required Logic reset,
    required CreditInterface<LogicType> upstream,
    required List<ReadyValidInterface<LogicType>> downstreams,
    required Logic selection,
    String name = 'credit_to_ready_valid_selective_fork',
  })  : outputCount = downstreams.length,
        super(
          definitionName: 'CreditToReadyValidSelectiveFork_selective_fork_core_'
              'N${downstreams.length}_W${upstream.data.width}_'
              '${payloadShapesIdentity([
                upstream.data,
                ...downstreams.map((port) => port.data)
              ])}',
          name: name,
        ) {
    if (downstreams.isEmpty || selection.width != downstreams.length) {
      throw ArgumentError('Selection must match non-empty downstreams.');
    }
    if (downstreams.any((port) => !rohdPayloadsCompatible(
        [upstream.data, port.data],
        ignoreConstantNames: true))) {
      throw ArgumentError('Payload shapes must be compatible.');
    }
    for (var index = 0; index < downstreams.length; index++) {
      downstreams[index].requireConsumerComposableWith(
        ReadyValidContract.readyAndValid,
        providerName: '$name output $index',
      );
    }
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
    addOutput('occupied');
    addOutput('overflow');

    final load = Logic(name: '${name}_load');
    final advance = Logic(name: '${name}_advance', width: outputCount);
    final payload = _upstream.data.cloneTyped();
    final core =
        SelectiveForkCoreFunctor<LogicType>(outputCount: outputCount).construct(
      SelectiveForkCoreRequest(
        clk: localClk,
        reset: localReset,
        payload: payload,
        selection: localSelection,
        load: load,
        advance: advance,
      ),
      name: '${name}_core',
    );
    final transferBits = List.generate(
      outputCount,
      (index) => Logic(name: '${name}_transfer_$index'),
    );
    for (var index = 0; index < outputCount; index++) {
      ReadyValidEgressAttachmentPolicy<LogicType>().attach(
        downstream: _downstreams[index],
        offerValid: core.outputValidMask[index],
        payload: core.retainedPayload,
        transfer: transferBits[index],
      );
    }
    advance <= transferBits.rconcat();
    final remainingAfter = (core.remaining & ~advance).named(
      '${name}_remaining_after',
    );
    final finalRelease =
        (core.occupied & core.remaining.or() & ~remainingAfter.or()).named(
      '${name}_final_release',
    );
    final emptyRelease = (core.loadAccepted & ~localSelection.or()).named(
      '${name}_empty_release',
    );
    final pendingReturn = Logic(name: '${name}_pending_return');
    final upstreamReturn = (pendingReturn | finalRelease).named(
      '${name}_upstream_return',
    );
    Sequential(
      localClk,
      reset: localReset,
      resetValues: {pendingReturn: 0},
      [pendingReturn < (emptyRelease | (pendingReturn & finalRelease))],
    );
    CreditIngressAttachmentPolicy<LogicType>(capacity: 1).attach(
      upstream: _upstream,
      canAccept: core.canLoad,
      slotReleased: upstreamReturn,
      accept: load,
      payload: payload,
      overflow: overflow,
      name: '$name upstream',
    );
    occupied <= core.occupied;
  }
}

/// One ReadyValid input selectively delivered to credited outputs.
/// {@category Flow Control}
class ReadyValidToCreditSelectiveFork<LogicType extends Logic> extends Module {
  /// Number of outputs.
  final int outputCount;

  /// Resolved output contracts.
  final List<ResolvedCreditContract> downstreamContracts;

  late final ReadyValidInterface<LogicType> _upstream;
  late final List<CreditInterface<LogicType>> _downstreams;
  late final List<Logic> _credits;

  /// High while selected outputs remain.
  Logic get occupied => output('occupied');

  /// Emitted output mask.
  Logic get emitted => output('emitted');

  /// Per-output credits.
  List<Logic> get downstreamCredits => UnmodifiableListView(_credits);

  /// One invalid-return bit per output.
  Logic get downstreamCreditOverflow => output('downstreamCreditOverflow');

  /// Creates a ReadyValid-input credited-output selective fork.
  ReadyValidToCreditSelectiveFork({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<LogicType> upstream,
    required List<CreditInterface<LogicType>> downstreams,
    required Logic selection,
    List<int>? initialDownstreamCredits,
    List<int>? maximumDownstreamCredits,
    List<CreditSameCyclePolicy>? sameCyclePolicies,
    CreditSameCyclePolicy? sameCyclePolicy,
    String name = 'ready_valid_to_credit_selective_fork',
  })  : outputCount = downstreams.length,
        downstreamContracts = _resolveOutputContracts(
          upstream: upstream,
          downstreams: downstreams,
          selection: selection,
          initialCredits: initialDownstreamCredits,
          maximumCredits: maximumDownstreamCredits,
          policies: sameCyclePolicies,
          commonPolicy: sameCyclePolicy,
          name: name,
        ),
        super(
          definitionName: 'ReadyValidToCreditSelectiveFork_selective_fork_core_'
              'N${downstreams.length}_'
              'C${_outputContractIdentity(
            upstream: upstream,
            downstreams: downstreams,
            selection: selection,
            initialCredits: initialDownstreamCredits,
            maximumCredits: maximumDownstreamCredits,
            policies: sameCyclePolicies,
            commonPolicy: sameCyclePolicy,
            name: name,
          )}_W${upstream.data.width}_${payloadShapesIdentity([
                upstream.data,
                ...downstreams.map((port) => port.data)
              ])}',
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
    _downstreams = UnmodifiableListView([
      for (var index = 0; index < outputCount; index++)
        addPairInterface(
          downstreams[index],
          PairRole.provider,
          uniquify: (original) => 'downstream_${index}_$original',
        ),
    ]);
    final localSelection = addInput('selection', selection, width: outputCount);
    addOutput('occupied');
    addOutput('emitted', width: outputCount);
    addOutput('downstreamCreditOverflow', width: outputCount);
    _credits = [
      for (var index = 0; index < outputCount; index++)
        addOutput(
          'downstreamCredits_$index',
          width: (downstreamContracts[index].maximumCredits + 1).log2Ceil,
        ),
    ];
    final load = Logic(name: '${name}_load');
    final advance = Logic(name: '${name}_advance', width: outputCount);
    final payload = _upstream.data.cloneTyped();
    final core =
        SelectiveForkCoreFunctor<LogicType>(outputCount: outputCount).construct(
      SelectiveForkCoreRequest(
        clk: localClk,
        reset: localReset,
        payload: payload,
        selection: localSelection,
        load: load,
        advance: advance,
      ),
      name: '${name}_core',
    );
    ReadyValidIngressAttachmentPolicy<LogicType>(
      supportsSameCycleReplacement: true,
    ).attach(
      upstream: _upstream,
      canAccept: core.canLoad,
      accept: load,
      payload: payload,
    );
    final emitBits = List.generate(
      outputCount,
      (index) => Logic(name: '${name}_emit_$index'),
    );
    final counters = [
      for (var index = 0; index < outputCount; index++)
        CreditEgressAttachmentPolicy<LogicType>(
          contract: downstreamContracts[index],
        ).attach(
          clk: localClk,
          reset: localReset,
          downstream: _downstreams[index],
          offerValid: core.outputValidMask[index],
          payload: core.retainedPayload,
          emit: emitBits[index],
          name: '${name}_egress_$index',
        ),
    ];
    advance <= emitBits.rconcat();
    final overflowBits = [
      for (var index = 0; index < outputCount; index++)
        counters[index].counter.overflow,
    ];
    for (var index = 0; index < outputCount; index++) {
      _credits[index] <= counters[index].counter.count;
    }
    occupied <= core.occupied;
    emitted <= advance;
    downstreamCreditOverflow <= overflowBits.rconcat();
  }
}
