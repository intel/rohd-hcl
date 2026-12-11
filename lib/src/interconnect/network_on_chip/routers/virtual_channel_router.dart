// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// virtual_channel_router.dart
// Protocol-neutral action interface for virtual-channel routing.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// One parent-driven `admit` action and the VC-tagged flit it presents.
/// {@category Interconnect}
typedef VirtualChannelRouterIngress<Payload extends Logic> = ({
  Logic admit,
  PoolRequest<Payload> request,
});

/// Admission condition and invalid-VC flag for one physical ingress port.
/// {@category Interconnect}
typedef VirtualChannelRouterIngressStatus = ({
  Logic canAdmit,
  Logic invalidInputVc,
});

/// One retained VC-tagged egress offer and its `valid` indication.
/// {@category Interconnect}
typedef VirtualChannelRouterOffer<Payload extends Logic> = ({
  Logic valid,
  PoolRequest<Payload> request,
});

/// A protocol-neutral virtual-channel router with independent ingress `admit`
/// and egress `take` actions.
///
/// Supports private per-VC queues or shared cached-head input storage,
/// separable or iSLIP switch allocation, optional output-VC class masking
/// (`outputVcCandidateGenerator`) for virtual subnetworks / escape VCs, and
/// per-output credit gating. Attach ready/valid, credit, or parent-scheduled
/// boundaries independently on ingress and egress.
/// {@category Interconnect}
class VirtualChannelRouter<LogicType extends Logic> extends Module {
  /// Number of physical input ports.
  final int inputCount;

  /// Number of physical output ports.
  final int outputCount;

  /// Number of virtual channels per physical input.
  final int inputVcCount;

  /// Number of allocatable virtual channels per physical output.
  final int outputVcCount;

  /// Admission status per physical input port.
  late final List<VirtualChannelRouterIngressStatus> ingressStatus;

  /// Retained egress offers per physical output port.
  late final List<VirtualChannelRouterOffer<LogicType>> offers;

  /// Retained occupancy of every input VC, flattened input-major.
  late final List<Logic> inputVcOccupancies;

  /// Input slots released by accepted queue-head transfers, input-major.
  Logic get inputVcDequeued => output('inputVcDequeued');

  /// One bit per non-empty input VC, flattened input-major.
  Logic get nonEmptyInputVcs => output('nonEmptyInputVcs');

  /// One bit per currently allocated output VC.
  Logic get allocatedOutputVcs => output('allocatedOutputVcs');

  /// One bit per physical output currently blocked by its selected VC credit.
  Logic get creditLimitedOutputs => output('creditLimitedOutputs');

  /// One bit per input VC whose first beat has no legal route/VC candidate.
  Logic get noRouteCandidate => output('noRouteCandidate');

  /// Creates a protocol-neutral virtual-channel router.
  VirtualChannelRouter({
    required Logic clk,
    required Logic reset,
    required List<VirtualChannelRouterIngress<LogicType>> ingress,
    required List<Logic> take,
    required List<Logic> creditReturnCounts,
    required int inputVcCount,
    required int outputVcCount,
    required int inputVcDepth,
    required List<int> maximumOutputVcCredits,
    required List<int> initialOutputVcCredits,
    required ReadyValidRouteCandidateGenerator<LogicType>
        routeCandidateGenerator,
    required TransactionStartPredicate<LogicType> isFirst,
    required TransactionCompletionPredicate<LogicType> isFinal,
    VirtualChannelInputBufferOrganization inputBufferOrganization =
        VirtualChannelInputBufferOrganization.privateQueues,
    BipartiteArbiterPolicy switchPolicy = BipartiteArbiterPolicy.roundRobin,
    VirtualChannelSwitchAllocator switchAllocator =
        VirtualChannelSwitchAllocator.separable,
    int? switchAllocatorIterations,
    ReadyValidOutputVcCandidateGenerator<LogicType>? outputVcCandidateGenerator,
    VirtualChannelRouterPipelineConfig pipelineConfig =
        const VirtualChannelRouterPipelineConfig(),
    Logic? flush,
    Logic? cancelInputVcs,
    super.name = 'virtual_channel_router',
  })  : inputCount = ingress.length,
        outputCount = take.length,
        inputVcCount = inputVcCount,
        outputVcCount = outputVcCount,
        super(
          definitionName: 'VirtualChannelRouter_'
              'I${ingress.length}_O${take.length}_'
              'IV${inputVcCount}_OV${outputVcCount}_D${inputVcDepth}_'
              'S${inputBufferOrganization.name}_'
              'A${switchPolicy.name}_M${switchAllocator.name}_'
              '${payloadShapesIdentity([
                for (final port in ingress) port.request.data,
              ])}',
        ) {
    if (ingress.isEmpty || take.isEmpty) {
      throw ArgumentError('Provide at least one ingress and one egress port.');
    }
    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);
    final localFlush = flush == null ? null : addInput('flush', flush);
    final localCancel = cancelInputVcs == null
        ? null
        : addInput('cancelInputVcs', cancelInputVcs,
            width: ingress.length * inputVcCount);
    final localCredits = [
      for (var i = 0; i < creditReturnCounts.length; i++)
        addInput('creditReturnCount$i', creditReturnCounts[i],
            width: creditReturnCounts[i].width),
    ];

    final upstreams = <ReadyValidInterface<PoolRequest<LogicType>>>[];
    final admits = <Logic>[];
    for (var i = 0; i < ingress.length; i++) {
      final admit = addInput('admit_$i', ingress[i].admit);
      final req = addTypedInput('ingress_$i', ingress[i].request);
      admits.add(admit);
      final rv = ReadyAndValidInterface<PoolRequest<LogicType>>(
        req.cloneTyped(name: '${name}_up_$i'),
      );
      rv.valid <= admit;
      rv.data <= req;
      upstreams.add(rv);
    }

    final downstreams = <ReadyValidInterface<PoolRequest<LogicType>>>[];
    final takes = <Logic>[];
    final templateData = ingress.first.request.data;
    for (var o = 0; o < take.length; o++) {
      final takeOut = addInput('take_$o', take[o]);
      takes.add(takeOut);
      final rv = ReadyAndValidInterface<PoolRequest<LogicType>>(
        PoolRequest<LogicType>(
          templateData.cloneTyped(name: '${name}_down_${o}_data'),
          poolCount: outputVcCount,
          name: '${name}_down_$o',
        ),
      );
      rv.ready <= takeOut;
      downstreams.add(rv);
    }

    final inner = inputBufferOrganization ==
            VirtualChannelInputBufferOrganization.sharedCachedHeads
        ? ReadyValidVirtualChannelRouter<LogicType>.sharedCachedHeads(
            clk: clock,
            reset: rst,
            upstreams: upstreams,
            downstreams: downstreams,
            creditReturnCounts: localCredits,
            inputVcCount: inputVcCount,
            outputVcCount: outputVcCount,
            inputCapacity: inputVcDepth,
            maximumOutputVcCredits: maximumOutputVcCredits,
            initialOutputVcCredits: initialOutputVcCredits,
            routeCandidateGenerator: routeCandidateGenerator,
            outputVcCandidateGenerator: outputVcCandidateGenerator,
            isFirst: isFirst,
            isFinal: isFinal,
            switchPolicy: switchPolicy,
            switchAllocator: switchAllocator,
            switchAllocatorIterations: switchAllocatorIterations,
            pipelineConfig: pipelineConfig,
            flush: localFlush,
            cancelInputVcs: localCancel,
            name: '${name}_datapath',
          )
        : ReadyValidVirtualChannelRouter<LogicType>(
            clk: clock,
            reset: rst,
            upstreams: upstreams,
            downstreams: downstreams,
            creditReturnCounts: localCredits,
            inputVcCount: inputVcCount,
            outputVcCount: outputVcCount,
            inputVcDepth: inputVcDepth,
            maximumOutputVcCredits: maximumOutputVcCredits,
            initialOutputVcCredits: initialOutputVcCredits,
            routeCandidateGenerator: routeCandidateGenerator,
            outputVcCandidateGenerator: outputVcCandidateGenerator,
            isFirst: isFirst,
            isFinal: isFinal,
            switchPolicy: switchPolicy,
            switchAllocator: switchAllocator,
            switchAllocatorIterations: switchAllocatorIterations,
            pipelineConfig: pipelineConfig,
            flush: localFlush,
            cancelInputVcs: localCancel,
            name: '${name}_datapath',
          );

    ingressStatus = UnmodifiableListView([
      for (var i = 0; i < inputCount; i++)
        (
          canAdmit: addOutput('canAdmit_$i')..gets(upstreams[i].ready),
          invalidInputVc: addOutput('invalidInputVc_$i')
            ..gets(inner.invalidInputVc[i]),
        ),
    ]);

    offers = UnmodifiableListView([
      for (var o = 0; o < outputCount; o++)
        (
          valid: addOutput('offerValid_$o')..gets(downstreams[o].valid),
          request: addTypedPayloadOutput(this, 'egress_$o', downstreams[o].data)
            ..gets(downstreams[o].data),
        ),
    ]);

    inputVcOccupancies = UnmodifiableListView([
      for (var lane = 0; lane < inner.inputVcOccupancies.length; lane++)
        addOutput('inputVcOccupancy$lane',
            width: inner.inputVcOccupancies[lane].width)
          ..gets(inner.inputVcOccupancies[lane]),
    ]);

    addOutput('inputVcDequeued', width: inner.inputVcDequeued.width) <=
        inner.inputVcDequeued;
    addOutput('nonEmptyInputVcs', width: inner.nonEmptyInputVcs.width) <=
        inner.nonEmptyInputVcs;
    addOutput('allocatedOutputVcs', width: inner.allocatedOutputVcs.width) <=
        inner.allocatedOutputVcs;
    addOutput('creditLimitedOutputs',
            width: inner.creditLimitedOutputs.width) <=
        inner.creditLimitedOutputs;
    addOutput('noRouteCandidate', width: inner.noRouteCandidate.width) <=
        inner.noRouteCandidate;
  }
}
