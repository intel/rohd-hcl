// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_virtual_channel_router.dart
// Baseline input-buffered virtual-channel router composition.
//
// 2026 September 8
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interconnect/network_on_chip/routers/virtual_channel_recovery_input.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

part 'ready_valid_recoverable_virtual_channel_router.dart';

/// Produces an allowed physical-output mask for a routed payload.
typedef ReadyValidRouteCandidateGenerator<LogicType extends Logic> = Logic
    Function(LogicType data);

/// Produces an allowed output-VC mask (`width == outputVcCount`) for a routed
/// payload arriving on `(inputPort, inputVc)`.
///
/// Use this to enforce virtual subnetworks (protocol-deadlock isolation),
/// escape VCs, or dateline VC switching.
typedef ReadyValidOutputVcCandidateGenerator<LogicType extends Logic> = Logic
    Function(LogicType data, int inputPort, int inputVc);

/// Switch-allocator algorithm used by [ReadyValidVirtualChannelRouter].
enum VirtualChannelSwitchAllocator {
  /// Single-pass grouped separable bipartite matching.
  separable,

  /// Multi-iteration iSLIP bipartite matching (requires
  /// `pipelineConfig.routeVcAllocation == true` or `inputVcCount == 1`).
  iterativeISlip,
}

/// Physical organization of each router input's virtual-channel storage.
enum VirtualChannelInputBufferOrganization {
  /// One independently allocated queue per virtual channel.
  privateQueues,

  /// One shared slot pool with a cached head per virtual channel.
  sharedCachedHeads,
}

/// Independently configurable virtual-channel router pipeline boundaries.
class VirtualChannelRouterPipelineConfig {
  /// Register one selected route/output-VC result per physical input.
  ///
  /// Enabling this boundary selects among the input's eligible VCs before
  /// global switch matching, which can reduce matching opportunities relative
  /// to the combined grouped arbiter.
  final bool routeVcAllocation;

  /// Register switch-allocation results before traversal.
  final bool switchAllocation;

  /// Register traversal results before downstream credit-gated delivery.
  final bool traversal;

  /// Creates a router pipeline configuration.
  const VirtualChannelRouterPipelineConfig({
    this.routeVcAllocation = false,
    this.switchAllocation = false,
    this.traversal = false,
  });

  /// Empty-pipeline cycles added by the enabled register boundaries.
  int get addedLatency =>
      (routeVcAllocation ? 1 : 0) +
      (switchAllocation ? 1 : 0) +
      (traversal ? 1 : 0);
}

class _VirtualChannelRouterToken<LogicType extends Logic>
    extends LogicStructure {
  LogicType get data => elements[0] as LogicType;

  Logic get resource => elements[1];

  Logic get lane => elements[2];

  Logic get finalBeat => elements[3];

  Logic get epoch => elements[4];

  final int resourceCount;

  final int laneCount;

  _VirtualChannelRouterToken(
    LogicType data, {
    required this.resourceCount,
    required this.laneCount,
    String? name,
  }) : super(
          [
            data,
            Logic(
              name: 'resource',
              width: max(1, resourceCount.log2Ceil),
            ),
            Logic(name: 'lane', width: max(1, laneCount.log2Ceil)),
            Logic(name: 'finalBeat'),
            Logic(name: 'epoch', width: 2),
          ],
          name: name ?? 'router_token',
        );

  _VirtualChannelRouterToken._clone(
    LogicStructure original,
    this.resourceCount,
    this.laneCount, {
    String? name,
  }) : super(
          original.elements.map((element) => element.cloneTyped()).toList(),
          name: name ?? original.name,
        );

  @override
  _VirtualChannelRouterToken<LogicType> clone({String? name}) =>
      _VirtualChannelRouterToken<LogicType>._clone(
        this,
        resourceCount,
        laneCount,
        name: name,
      );
}

String _inputStorageIdentity<LogicType extends Logic>(
  VirtualChannelInputBufferOrganization organization,
  ReadyValidStorageQueueFunctor<LogicType> privateImplementation,
  ParallelHeadSharedMultiQueueFunctor<LogicType>? sharedImplementation,
) =>
    switch (organization) {
      VirtualChannelInputBufferOrganization.privateQueues =>
        privateImplementation.identity,
      VirtualChannelInputBufferOrganization.sharedCachedHeads =>
        sharedImplementation!.identity,
    };

String _switchAllocatorIdentity(
  VirtualChannelSwitchAllocator allocator,
  int? iterations,
) =>
    allocator == VirtualChannelSwitchAllocator.separable
        ? ''
        : 'MiSlip${iterations ?? ''}_';

class _VirtualChannelRecoveryHooks {
  final Logic aborting;
  final Logic retire;
  final Logic heldOutputs;

  _VirtualChannelRecoveryHooks(this.aborting, this.retire, this.heldOutputs);
}

/// A baseline input-buffered virtual-channel router.
///
/// Each physical input owns either a [ReadyValidQueueBank] of private input VCs
/// or a [ReadyValidCachedHeadSharedMultiQueue] with one shared slot pool. The
/// head of every VC independently participates in output-VC allocation. A
/// [FramedResourceOwner] retains the selected output VC through the
/// accepted final beat. One VC per physical input then participates in legal
/// bipartite switch matching and typed crossbar traversal.
///
/// Output VC identities are local to each physical output and are carried in
/// the `pool` field of [downstreams]. Per-output
/// [ReadyValidMultiPoolCreditGate] instances debit the selected output VC only
/// when the external transfer is accepted. `creditReturnCounts` replenishes
/// those pools independently.
///
/// `routeCandidateGenerator`, `isFirst`, and `isFinal` keep packet format and
/// topology policy outside this component. Both storage organizations share the
/// same ownership, matching, credit, and traversal policy.
///
/// [pipelineConfig] independently inserts full-throughput two-entry register
/// slices after route/output-VC allocation, switch allocation, and traversal.
/// Every enabled boundary adds one cycle of empty-pipeline latency. Pipeline
/// tokens carry source-lane, output-resource, final-beat, and
/// cancellation-epoch metadata. Output-VC ownership is therefore retained until
/// a pipelined tail is externally accepted rather than merely accepted into an
/// internal stage.
///
/// Cancellation and flush are destructive recovery operations. A system using
/// them after any flit of a packet has left this router must independently
/// discard or recover the corresponding downstream partial packet.
/// [cancelInputVcs] releases output-VC ownership but does not remove retained
/// beats from the input queue. A canceled packet whose remaining head is not a
/// first beat therefore requires [flush] or an external protocol-specific drain
/// before that input VC can carry new traffic. After cancellation, the
/// affected input VC cannot enter another packet into the router pipeline
/// until its canceled pipeline tokens have drained.
/// {@category Interconnect}
class ReadyValidVirtualChannelRouter<LogicType extends Logic> extends Module {
  /// Number of physical input ports.
  final int inputCount;

  /// Number of physical output ports.
  final int outputCount;

  /// Number of virtual channels per physical input.
  final int inputVcCount;

  /// Number of allocatable virtual channels per physical output.
  final int outputVcCount;

  /// Total number of input virtual channels.
  int get inputLaneCount => inputCount * inputVcCount;

  /// Total number of output virtual-channel resources.
  int get outputResourceCount => outputCount * outputVcCount;

  /// Per-VC depth for private queues or aggregate capacity for shared storage.
  final int inputVcDepth;

  /// Selected input-VC storage implementation.
  final ReadyValidStorageQueueFunctor<LogicType> inputStorageImplementation;

  /// Selected shared input-VC storage implementation, when configured.
  final ParallelHeadSharedMultiQueueFunctor<LogicType>?
      sharedInputStorageImplementation;

  /// Physical organization selected for each input buffer.
  final VirtualChannelInputBufferOrganization inputBufferOrganization;

  /// Switch-matching policy.
  final BipartiteArbiterPolicy switchPolicy;

  /// Switch-allocator algorithm.
  final VirtualChannelSwitchAllocator switchAllocator;

  /// Enabled route, switch, and traversal register boundaries.
  final VirtualChannelRouterPipelineConfig pipelineConfig;

  /// One pool-tagged ingress stream per physical input.
  late final List<ReadyValidInterface<PoolRequest<LogicType>>> upstreams;

  /// One output-VC-tagged egress stream per physical output.
  late final List<IrrevocableReadyValidInterface<PoolRequest<LogicType>>>
      downstreams;

  /// Retained occupancy of every input VC, flattened input-major.
  late final List<Logic> inputVcOccupancies;

  late final Logic _inFlight;
  late final LogicArray _resourceByLane;
  late final Logic _ownershipActive;

  /// Input slots released by accepted queue-head transfers, input-major.
  ///
  /// Each asserted bit represents one slot freed on this edge. Destructive
  /// flushes do not produce a return for each discarded entry; connected
  /// credit accounts must instead be recovered together.
  Logic get inputVcDequeued => output('inputVcDequeued');

  /// Input VCs waiting for their canceled pipeline tokens to drain.
  ///
  /// Bits are input-major. Clearing a bit does not purge the input queue or
  /// recover any partial packet already sent downstream.
  Logic get cancelPendingInputVcs => output('cancelPendingInputVcs');

  /// One bit per non-empty input VC, flattened input-major.
  Logic get nonEmptyInputVcs => output('nonEmptyInputVcs');

  /// One bit per currently allocated output VC.
  Logic get allocatedOutputVcs => output('allocatedOutputVcs');

  /// One bit per physical output currently blocked by its selected VC credit.
  Logic get creditLimitedOutputs => output('creditLimitedOutputs');

  /// One bit per ingress with an invalid input-VC identity.
  Logic get invalidInputVc => output('invalidInputVc');

  /// One bit per input VC whose first beat has no legal route candidate.
  Logic get noRouteCandidate => output('noRouteCandidate');

  /// Invalid output-VC releases reported in input-VC lane order.
  Logic get invalidOutputVcRelease => output('invalidOutputVcRelease');

  /// Duplicate output-VC releases reported in input-VC lane order.
  Logic get duplicateOutputVcRelease => output('duplicateOutputVcRelease');

  /// Invalid committed switch crosspoints.
  Logic get invalidSwitchCommit => output('invalidSwitchCommit');

  /// One bit per input whose shared storage violated its dequeue contract.
  ///
  /// This indicates either multiple accepted VC heads for one physical input or
  /// an accepted head use that the selected storage could not commit.
  Logic get invalidInputStorageCommit => output('invalidInputStorageCommit');

  /// Module clock.
  @protected
  late final Logic clk;

  /// Module reset.
  @protected
  late final Logic reset;

  /// Destructive synchronous input-queue flush.
  @protected
  late final Logic flush;

  /// Per-input-VC cancellation requests.
  @protected
  late final Logic cancelInputVcs;

  /// Creates a baseline private-buffered virtual-channel router.
  factory ReadyValidVirtualChannelRouter({
    required Logic clk,
    required Logic reset,
    required List<ReadyValidInterface<PoolRequest<LogicType>>> upstreams,
    required List<ReadyValidInterface<PoolRequest<LogicType>>> downstreams,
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
    int requestedInputStorageLatency = 1,
    int inputOutputBufferDepth = 1,
    ReadyValidStorageQueueFunctor<LogicType>? inputStorageImplementation,
    BipartiteArbiterPolicy switchPolicy = BipartiteArbiterPolicy.roundRobin,
    VirtualChannelSwitchAllocator switchAllocator =
        VirtualChannelSwitchAllocator.separable,
    int? switchAllocatorIterations,
    ReadyValidOutputVcCandidateGenerator<LogicType>? outputVcCandidateGenerator,
    VirtualChannelRouterPipelineConfig pipelineConfig =
        const VirtualChannelRouterPipelineConfig(),
    Logic? flush,
    Logic? cancelInputVcs,
    String name = 'ready_valid_virtual_channel_router',
  }) {
    final selectedStorage = inputStorageImplementation ??
        readyValidPortableStorageQueueImplementation<LogicType>();
    return ReadyValidVirtualChannelRouter<LogicType>._(
      clk: clk,
      reset: reset,
      upstreams: upstreams,
      downstreams: downstreams,
      creditReturnCounts: creditReturnCounts,
      inputVcCount: inputVcCount,
      outputVcCount: outputVcCount,
      inputVcDepth: inputVcDepth,
      maximumOutputVcCredits: maximumOutputVcCredits,
      initialOutputVcCredits: initialOutputVcCredits,
      routeCandidateGenerator: routeCandidateGenerator,
      outputVcCandidateGenerator: outputVcCandidateGenerator,
      isFirst: isFirst,
      isFinal: isFinal,
      requestedInputStorageLatency: requestedInputStorageLatency,
      inputOutputBufferDepth: inputOutputBufferDepth,
      inputStorageImplementation: selectedStorage,
      inputBufferOrganization:
          VirtualChannelInputBufferOrganization.privateQueues,
      sharedInputStorageImplementation: null,
      switchPolicy: switchPolicy,
      switchAllocator: switchAllocator,
      switchAllocatorIterations: switchAllocatorIterations,
      pipelineConfig: pipelineConfig,
      flush: flush,
      cancelInputVcs: cancelInputVcs,
      name: name,
    );
  }

  /// Creates a baseline router with shared cached-head storage per input.
  factory ReadyValidVirtualChannelRouter.sharedCachedHeads({
    required Logic clk,
    required Logic reset,
    required List<ReadyValidInterface<PoolRequest<LogicType>>> upstreams,
    required List<ReadyValidInterface<PoolRequest<LogicType>>> downstreams,
    required List<Logic> creditReturnCounts,
    required int inputVcCount,
    required int outputVcCount,
    required int inputCapacity,
    required List<int> maximumOutputVcCredits,
    required List<int> initialOutputVcCredits,
    required ReadyValidRouteCandidateGenerator<LogicType>
        routeCandidateGenerator,
    required TransactionStartPredicate<LogicType> isFirst,
    required TransactionCompletionPredicate<LogicType> isFinal,
    ParallelHeadSharedMultiQueueFunctor<LogicType>? inputStorageImplementation,
    BipartiteArbiterPolicy switchPolicy = BipartiteArbiterPolicy.roundRobin,
    VirtualChannelSwitchAllocator switchAllocator =
        VirtualChannelSwitchAllocator.separable,
    int? switchAllocatorIterations,
    ReadyValidOutputVcCandidateGenerator<LogicType>? outputVcCandidateGenerator,
    VirtualChannelRouterPipelineConfig pipelineConfig =
        const VirtualChannelRouterPipelineConfig(),
    Logic? flush,
    Logic? cancelInputVcs,
    String name = 'ready_valid_shared_virtual_channel_router',
  }) =>
      ReadyValidVirtualChannelRouter<LogicType>._(
        clk: clk,
        reset: reset,
        upstreams: upstreams,
        downstreams: downstreams,
        creditReturnCounts: creditReturnCounts,
        inputVcCount: inputVcCount,
        outputVcCount: outputVcCount,
        inputVcDepth: inputCapacity,
        maximumOutputVcCredits: maximumOutputVcCredits,
        initialOutputVcCredits: initialOutputVcCredits,
        routeCandidateGenerator: routeCandidateGenerator,
        outputVcCandidateGenerator: outputVcCandidateGenerator,
        isFirst: isFirst,
        isFinal: isFinal,
        requestedInputStorageLatency: 0,
        inputOutputBufferDepth: 0,
        inputStorageImplementation:
            readyValidPortableStorageQueueImplementation<LogicType>(),
        inputBufferOrganization:
            VirtualChannelInputBufferOrganization.sharedCachedHeads,
        sharedInputStorageImplementation: inputStorageImplementation ??
            readyValidCachedHeadSharedMultiQueueFunctor<LogicType>(),
        switchPolicy: switchPolicy,
        switchAllocator: switchAllocator,
        switchAllocatorIterations: switchAllocatorIterations,
        pipelineConfig: pipelineConfig,
        flush: flush,
        cancelInputVcs: cancelInputVcs,
        name: name,
      );

  ReadyValidVirtualChannelRouter._({
    required Logic clk,
    required Logic reset,
    required List<ReadyValidInterface<PoolRequest<LogicType>>> upstreams,
    required List<ReadyValidInterface<PoolRequest<LogicType>>> downstreams,
    required List<Logic> creditReturnCounts,
    required this.inputVcCount,
    required this.outputVcCount,
    required this.inputVcDepth,
    required List<int> maximumOutputVcCredits,
    required List<int> initialOutputVcCredits,
    required ReadyValidRouteCandidateGenerator<LogicType>
        routeCandidateGenerator,
    required TransactionStartPredicate<LogicType> isFirst,
    required TransactionCompletionPredicate<LogicType> isFinal,
    required int requestedInputStorageLatency,
    required int inputOutputBufferDepth,
    required this.inputStorageImplementation,
    required this.inputBufferOrganization,
    required this.sharedInputStorageImplementation,
    required this.switchPolicy,
    required this.pipelineConfig,
    required super.name,
    this.switchAllocator = VirtualChannelSwitchAllocator.separable,
    int? switchAllocatorIterations,
    ReadyValidOutputVcCandidateGenerator<LogicType>? outputVcCandidateGenerator,
    Logic? flush,
    Logic? cancelInputVcs,
    _VirtualChannelRecoveryHooks? recovery,
  })  : inputCount = upstreams.length,
        outputCount = downstreams.length,
        super(
          definitionName: 'ReadyValidVirtualChannelRouter_'
              'I${upstreams.length}_O${downstreams.length}_'
              'IV${inputVcCount}_OV${outputVcCount}_D${inputVcDepth}_'
              'L${requestedInputStorageLatency}_'
              'B${inputOutputBufferDepth}_'
              'S${inputBufferOrganization.name}_'
              '${_inputStorageIdentity(
            inputBufferOrganization,
            inputStorageImplementation,
            sharedInputStorageImplementation,
          )}_'
              'A${switchPolicy.name}_'
              '${_switchAllocatorIdentity(
            switchAllocator,
            switchAllocatorIterations,
          )}'
              '${outputVcCandidateGenerator == null ? '' : 'VCMask_'}'
              'P${pipelineConfig.routeVcAllocation ? 1 : 0}'
              '${pipelineConfig.switchAllocation ? 1 : 0}'
              '${pipelineConfig.traversal ? 1 : 0}_'
              '${recovery == null ? '' : 'Recovery_'}'
              '${payloadWidthsLabel([
                ...upstreams.map((port) => port.data.data),
                ...downstreams.map((port) => port.data.data)
              ])}',
        ) {
    if (inputCount < 1 ||
        outputCount < 1 ||
        inputVcCount < 1 ||
        outputVcCount < 1 ||
        inputVcDepth < 1) {
      throw ArgumentError(
          'Port counts, VC counts, and input VC depth must be positive.');
    }
    if (upstreams.any((upstream) => upstream.data.poolCount != inputVcCount) ||
        downstreams
            .any((downstream) => downstream.data.poolCount != outputVcCount)) {
      throw ArgumentError(
          'Ingress and egress pool identities must match their VC counts.');
    }
    if (!rohdPayloadsCompatible([
      ...upstreams.map((port) => port.data.data),
      ...downstreams.map((port) => port.data.data),
    ], ignoreConstantNames: true)) {
      throw ArgumentError('Router payload shapes must be compatible.');
    }
    if (maximumOutputVcCredits.length != outputResourceCount ||
        initialOutputVcCredits.length != outputResourceCount ||
        creditReturnCounts.length != outputResourceCount) {
      throw ArgumentError('Output credit configuration must contain one entry '
          'per physical-output VC.');
    }
    if (maximumOutputVcCredits.any((credit) => credit < 1) ||
        initialOutputVcCredits.indexed.any((entry) =>
            entry.$2 < 0 || entry.$2 > maximumOutputVcCredits[entry.$1])) {
      throw ArgumentError(
          'Initial output credits must fit positive maximum balances.');
    }

    this.clk = addInput('clk', clk);
    this.reset = addInput('reset', reset);
    this.flush = flush == null ? Const(0) : addInput('flush', flush);
    this.cancelInputVcs = cancelInputVcs == null
        ? Const(0, width: inputLaneCount)
        : addInput(
            'cancelInputVcs',
            cancelInputVcs,
            width: inputLaneCount,
          );
    final localCreditReturns = [
      for (var resource = 0; resource < outputResourceCount; resource++)
        addInput(
          'creditReturnCount$resource',
          creditReturnCounts[resource],
          width: creditReturnCounts[resource].width,
        ),
    ];
    this.upstreams = UnmodifiableListView([
      for (var input = 0; input < inputCount; input++)
        addPairInterface(
          upstreams[input],
          PairRole.consumer,
          uniquify: (original) => 'upstream_${input}_$original',
        ),
    ]);
    this.downstreams = UnmodifiableListView([
      for (var output = 0; output < outputCount; output++)
        addPairInterfaceFrom(
          IrrevocableReadyValidInterface<PoolRequest<LogicType>>(
            downstreams[output].data.cloneTyped(),
          ),
          downstreams[output],
          PairRole.provider,
          uniquify: (original) => 'downstream_${output}_$original',
        ),
    ]);

    addOutput('nonEmptyInputVcs', width: inputLaneCount);
    addOutput('inputVcDequeued', width: inputLaneCount);
    addOutput('cancelPendingInputVcs', width: inputLaneCount);
    addOutput('allocatedOutputVcs', width: outputResourceCount);
    addOutput('creditLimitedOutputs', width: outputCount);
    addOutput('invalidInputVc', width: inputCount);
    addOutput('noRouteCandidate', width: inputLaneCount);
    addOutput('invalidOutputVcRelease', width: inputLaneCount);
    addOutput('duplicateOutputVcRelease', width: inputLaneCount);
    addOutput(
      'invalidSwitchCommit',
      width: (pipelineConfig.routeVcAllocation ? inputCount : inputLaneCount) *
          outputCount,
    );
    addOutput('invalidInputStorageCommit', width: inputCount);

    final queueHeads = <IrrevocableReadyValidInterface<LogicType>>[];
    final queueOccupanciesByInput = <List<Logic>>[];
    final invalidInputVcSignals = <Logic>[];
    final invalidStorageCommitSignals = <Logic>[];
    for (var input = 0; input < inputCount; input++) {
      final heads = [
        for (var vc = 0; vc < inputVcCount; vc++)
          IrrevocableReadyValidInterface<LogicType>(
            this
                .upstreams[input]
                .data
                .data
                .cloneTyped(name: 'input_${input}_vc_${vc}_head'),
          ),
      ];
      if (inputBufferOrganization ==
          VirtualChannelInputBufferOrganization.privateQueues) {
        final bank = ReadyValidQueueBank<LogicType>(
          clk: this.clk,
          reset: this.reset,
          flush: this.flush,
          enqueue: this.upstreams[input],
          downstreams: heads,
          storageDepth: inputVcDepth,
          requestedStorageLatency: requestedInputStorageLatency,
          outputBufferDepth: inputOutputBufferDepth,
          storageImplementation: inputStorageImplementation,
          name: 'input_${input}_queues',
        );
        queueOccupanciesByInput.add(bank.queueOccupancies);
        invalidInputVcSignals.add(bank.invalidEnqueueQueue);
        invalidStorageCommitSignals.add(Const(0));
      } else {
        final dequeueRequest = ReadyAndValidInterface<Logic>(
          Logic(
            name: 'input_${input}_dequeue_queue',
            width: max(1, inputVcCount.log2Ceil),
          ),
        );
        final shared = sharedInputStorageImplementation!(
          clk: this.clk,
          reset: this.reset,
          flush: this.flush,
          enqueue: this.upstreams[input],
          dequeueRequest: dequeueRequest,
          queueCount: inputVcCount,
          capacity: inputVcDepth,
          name: 'input_${input}_shared_queues',
        );
        Logic selectedVc = Const(0, width: dequeueRequest.data.width);
        Logic anyAccepted = Const(0);
        Logic multipleAccepted = Const(0);
        for (var vc = 0; vc < inputVcCount; vc++) {
          heads[vc].valid <= shared.headAvailableQueues[vc];
          heads[vc].data <= shared.queueHeads[vc];
          final accepted =
              heads[vc].accepted.named('input_${input}_vc_${vc}_pop');
          multipleAccepted = multipleAccepted | (anyAccepted & accepted);
          anyAccepted = anyAccepted | accepted;
          selectedVc = mux(
            accepted,
            Const(vc, width: dequeueRequest.data.width),
            selectedVc,
          );
        }
        dequeueRequest.valid <= anyAccepted;
        dequeueRequest.data <= selectedVc;
        queueOccupanciesByInput.add(shared.queueOccupancies);
        invalidInputVcSignals.add(shared.invalidEnqueueQueue);
        invalidStorageCommitSignals.add(
          (multipleAccepted | (anyAccepted & ~dequeueRequest.ready))
              .named('input_${input}_invalid_storage_commit'),
        );
      }
      queueHeads.addAll(heads);
    }
    final occupancyWidth = queueOccupanciesByInput
        .expand((occupancies) => occupancies)
        .map((occupancy) => occupancy.width)
        .reduce(max);
    inputVcOccupancies = UnmodifiableListView([
      for (var lane = 0; lane < inputLaneCount; lane++)
        addOutput('inputVcOccupancy$lane', width: occupancyWidth),
    ]);
    for (var input = 0; input < inputCount; input++) {
      for (var vc = 0; vc < inputVcCount; vc++) {
        final lane = input * inputVcCount + vc;
        inputVcOccupancies[lane] <=
            queueOccupanciesByInput[input][vc].zeroExtend(occupancyWidth);
      }
    }
    nonEmptyInputVcs <=
        queueHeads.map((head) => head.valid).toList(growable: false).rconcat();
    inputVcDequeued <=
        queueHeads
            .map((head) => head.accepted & ~this.reset & ~this.flush)
            .toList(growable: false)
            .rconcat();
    invalidInputVc <= invalidInputVcSignals.toList(growable: false).rconcat();
    invalidInputStorageCommit <=
        invalidStorageCommitSignals.toList(growable: false).rconcat();

    final recovering = recovery == null
        ? null
        : addInput('recovering', recovery.aborting, width: inputLaneCount);
    final retire = recovery == null
        ? null
        : addInput('retire', recovery.retire, width: inputLaneCount);
    final heldOutputs = recovery == null
        ? null
        : addInput('heldOutputs', recovery.heldOutputs, width: outputCount);
    final ownerHeads = recovery == null
        ? queueHeads
        : [
            for (final head in queueHeads)
              IrrevocableReadyValidInterface(head.data.cloneTyped()),
          ];
    if (recovering != null) {
      for (var input = 0; input < inputCount; input++) {
        final firstLane = input * inputVcCount;
        final discards = [
          for (var lane = firstLane; lane < firstLane + inputVcCount; lane++)
            recovering[lane] & queueHeads[lane].valid,
        ];
        if (inputBufferOrganization ==
            VirtualChannelInputBufferOrganization.privateQueues) {
          for (var vc = 0; vc < inputVcCount; vc++) {
            final lane = firstLane + vc;
            ownerHeads[lane].valid <=
                queueHeads[lane].valid & ~recovering[lane];
            ownerHeads[lane].data <= queueHeads[lane].data;
            queueHeads[lane].ready <= ownerHeads[lane].accepted | discards[vc];
          }
        } else {
          // Give each class turns at the single shared dequeue port.
          final discardTurn = Logic(name: 'discard_turn_$input');
          final anyDiscard = discards.rconcat().or();
          final reserveForDiscard = discardTurn & anyDiscard;
          final normalPop = [
            for (var vc = 0; vc < inputVcCount; vc++)
              ownerHeads[firstLane + vc].accepted,
          ].rconcat().or();
          final grants = PolicyArbiter(
            discards,
            clk: this.clk,
            reset: this.reset,
            policy: roundRobinArbitrationPolicy,
            advanceMode: ArbitrationAdvanceMode.onAccepted,
            accepted: anyDiscard & ~normalPop,
            name: 'discard_arbiter_$input',
          ).grants;
          for (var vc = 0; vc < inputVcCount; vc++) {
            final lane = firstLane + vc;
            ownerHeads[lane].valid <=
                queueHeads[lane].valid & ~recovering[lane] & ~reserveForDiscard;
            ownerHeads[lane].data <= queueHeads[lane].data;
            queueHeads[lane].ready <=
                ownerHeads[lane].accepted | (grants[vc] & ~normalPop);
          }
          Sequential(this.clk, reset: this.reset, resetValues: {
            discardTurn: 0
          }, [
            discardTurn < (anyDiscard & ~discardTurn),
          ]);
        }
      }
    }

    final resourceWidth = max(1, outputResourceCount.log2Ceil);
    final allocationInterfaces = [
      for (var lane = 0; lane < inputLaneCount; lane++)
        IrrevocableReadyValidInterface<Logic>(
          Logic(
            name: 'allocation_$lane',
            width: resourceWidth,
          ),
        ),
    ];
    final releaseInterfaces = [
      for (var lane = 0; lane < inputLaneCount; lane++)
        ReadyAndValidInterface<TagRelease>(
          TagRelease(
            tagWidth: resourceWidth,
            name: 'release_$lane',
          ),
        ),
    ];
    final completionByLane = [
      for (var lane = 0; lane < inputLaneCount; lane++)
        Logic(name: 'lane_${lane}_completion'),
    ];
    final laneEpochs = [
      for (var lane = 0; lane < inputLaneCount; lane++)
        Logic(name: 'lane_${lane}_epoch', width: 2),
    ];
    final retainOutput = recovery != null &&
        !pipelineConfig.switchAllocation &&
        !pipelineConfig.traversal;
    final pipelineCapacity =
        2 * (pipelineConfig.addedLatency + (retainOutput ? 1 : 0));
    final inFlightWidth = max(1, (pipelineCapacity + 2).log2Ceil);
    final laneInFlight = [
      for (var lane = 0; lane < inputLaneCount; lane++)
        Logic(name: 'lane_${lane}_in_flight', width: inFlightWidth),
    ];
    final laneCancelPending = [
      for (var lane = 0; lane < inputLaneCount; lane++)
        Logic(name: 'lane_${lane}_cancel_pending'),
    ];
    cancelPendingInputVcs <= laneCancelPending.rconcat();
    final cancelWasHigh = [
      for (var lane = 0; lane < inputLaneCount; lane++)
        Logic(name: 'lane_${lane}_cancel_was_high'),
    ];
    Sequential(
      this.clk,
      reset: this.reset | this.flush,
      resetValues: {
        for (final epoch in laneEpochs) epoch: 0,
        for (final previous in cancelWasHigh) previous: 0,
        for (final pending in laneCancelPending) pending: 0,
      },
      [
        for (var lane = 0; lane < inputLaneCount; lane++)
          If(
              this.cancelInputVcs[lane] &
                  ~cancelWasHigh[lane] &
                  ~laneCancelPending[lane],
              then: [
                laneEpochs[lane] < laneEpochs[lane] + 1,
              ]),
        for (var lane = 0; lane < inputLaneCount; lane++)
          If(this.cancelInputVcs[lane] & laneInFlight[lane].neq(0), then: [
            laneCancelPending[lane] < 1,
          ], orElse: [
            If(laneInFlight[lane].eq(0), then: [
              laneCancelPending[lane] < 0,
            ]),
          ]),
        for (var lane = 0; lane < inputLaneCount; lane++)
          cancelWasHigh[lane] < this.cancelInputVcs[lane],
      ],
    );
    final ownerOutputs = [
      for (var lane = 0; lane < inputLaneCount; lane++)
        ReadyAndValidInterface<LogicType>(
          queueHeads[lane].data.cloneTyped(name: 'owned_$lane'),
        ),
    ];
    final owners = [
      for (var lane = 0; lane < inputLaneCount; lane++)
        FramedResourceOwner<LogicType>(
          clk: this.clk,
          reset: this.reset,
          beatValid: ownerHeads[lane].valid,
          beat: ownerHeads[lane].data,
          transfer: ownerOutputs[lane].accepted,
          allocate: allocationInterfaces[lane].valid,
          allocatedResource: allocationInterfaces[lane].data,
          takeRelease: releaseInterfaces[lane].ready,
          resourceCount: outputResourceCount,
          isFirst: isFirst,
          isFinal: isFinal,
          cancel: this.flush |
              this.cancelInputVcs[lane] |
              (retire?[lane] ?? Const(0)),
          completion: completionByLane[lane],
          name: 'owner_$lane',
        ),
    ];
    // Internal offers are revocable; cancellation must not dequeue a blocked
    // input beat just to drain an irrevocable owner shell.
    for (var lane = 0; lane < inputLaneCount; lane++) {
      ownerHeads[lane].ready <=
          ownerOutputs[lane].ready & owners[lane].canTransfer;
      allocationInterfaces[lane].ready <=
          ownerOutputs[lane].ready & owners[lane].canAllocate;
      ownerOutputs[lane].valid <= owners[lane].transferValid;
      ownerOutputs[lane].data <= ownerHeads[lane].data;
      releaseInterfaces[lane].valid <= owners[lane].releaseValid;
      releaseInterfaces[lane].data.tag <= owners[lane].releaseResource;
    }
    if (recovery != null) {
      _resourceByLane = addOutputArray('resourceByLane',
          dimensions: [inputLaneCount], elementWidth: resourceWidth);
      _ownershipActive = addOutput('ownershipActive', width: inputLaneCount);
      _ownershipActive <=
          owners.map((owner) => owner.ownershipActive).toList().rconcat();
      _inFlight = addOutput('inFlight', width: inputLaneCount);
      _inFlight <= laneInFlight.map((count) => count.neq(0)).toList().rconcat();
      for (var lane = 0; lane < inputLaneCount; lane++) {
        _resourceByLane.elements[lane] <= owners[lane].resource;
      }
    }

    final allocationRequests = <Logic>[];
    final allocationMasks = <Logic>[];
    final missingRoute = <Logic>[];
    for (var lane = 0; lane < inputLaneCount; lane++) {
      final first = isFirst(queueHeads[lane].data).named('lane_${lane}_first');
      final routeCandidates = routeCandidateGenerator(queueHeads[lane].data);
      if (routeCandidates.width != outputCount) {
        throw ArgumentError(
            'routeCandidateGenerator must return $outputCount bits.');
      }
      final request = (ownerHeads[lane].valid &
              first &
              ~owners[lane].ownershipActive &
              ~this.flush &
              ~laneCancelPending[lane] &
              ~this.cancelInputVcs[lane])
          .named('lane_${lane}_allocation_request');
      allocationRequests.add(request);
      final inputPort = lane ~/ inputVcCount;
      final inputVc = lane % inputVcCount;
      final vcCandidates = outputVcCandidateGenerator?.call(
        queueHeads[lane].data,
        inputPort,
        inputVc,
      );
      if (vcCandidates != null && vcCandidates.width != outputVcCount) {
        throw ArgumentError(
            'outputVcCandidateGenerator must return $outputVcCount bits.');
      }
      final mask = [
        for (var output = 0; output < outputCount; output++)
          for (var vc = 0; vc < outputVcCount; vc++)
            if (vcCandidates == null)
              routeCandidates[output]
            else
              routeCandidates[output] & vcCandidates[vc],
      ].reversed.toList(growable: false).concat();
      missingRoute.add(request & ~mask.or());
      allocationMasks.add(mask);
    }
    noRouteCandidate <= missingRoute.rconcat();

    final restore =
        ReadyAndValidInterface<Logic>(Logic(width: outputResourceCount));
    restore.valid <= Const(0);
    restore.data <= Const(0, width: outputResourceCount);
    final outputVcPool = ReadyValidMultiIndexPool(
      clk: this.clk,
      reset: this.reset,
      quiesce: Const(0),
      allocations: allocationInterfaces,
      releases: releaseInterfaces,
      restore: restore,
      capacity: outputResourceCount,
      allocationRequests: allocationRequests,
      allocationMasks: allocationMasks,
      allocationWithdraws: [
        for (var lane = 0; lane < inputLaneCount; lane++)
          this.flush |
              this.cancelInputVcs[lane] |
              laneCancelPending[lane] |
              (recovering?[lane] ?? Const(0)),
      ],
      name: 'output_vc_pool',
    );
    allocatedOutputVcs <= outputVcPool.allocatedMask;
    invalidOutputVcRelease <= outputVcPool.invalidReleases;
    duplicateOutputVcRelease <= outputVcPool.doubleReleases;

    ReadyValidInterface<_VirtualChannelRouterToken<LogicType>> addPipelineSlice(
      ReadyValidInterface<_VirtualChannelRouterToken<LogicType>> upstream,
      String stageName,
    ) {
      final downstream =
          ReadyAndValidInterface<_VirtualChannelRouterToken<LogicType>>(
        upstream.data.cloneTyped(name: '${stageName}_token'),
      );
      ReadyValidRegisterSlice<_VirtualChannelRouterToken<LogicType>>(
        clk: this.clk,
        reset: this.reset,
        flush: this.flush,
        upstream: upstream,
        downstream: downstream,
        name: stageName,
      );
      return downstream;
    }

    Logic tokenCancelled(_VirtualChannelRouterToken<LogicType> token) {
      Logic cancelled = Const(0);
      for (var lane = 0; lane < inputLaneCount; lane++) {
        cancelled = cancelled |
            (token.lane.eq(lane) &
                (this.cancelInputVcs[lane] |
                    (recovering?[lane] ?? Const(0)) |
                    token.epoch.neq(laneEpochs[lane])));
      }
      return cancelled;
    }

    final ownerTokens = [
      for (var lane = 0; lane < inputLaneCount; lane++)
        ReadyAndValidInterface<_VirtualChannelRouterToken<LogicType>>(
          _VirtualChannelRouterToken<LogicType>(
            ownerOutputs[lane].data.cloneTyped(name: 'data'),
            resourceCount: outputResourceCount,
            laneCount: inputLaneCount,
            name: 'owner_${lane}_token',
          ),
        ),
    ];
    for (var lane = 0; lane < inputLaneCount; lane++) {
      ownerTokens[lane].valid <=
          ownerOutputs[lane].valid & ~laneCancelPending[lane];
      ownerTokens[lane].data.data <= ownerOutputs[lane].data;
      ownerTokens[lane].data.resource <= owners[lane].resource;
      ownerTokens[lane].data.lane <=
          Const(lane, width: ownerTokens[lane].data.lane.width);
      ownerTokens[lane].data.finalBeat <= isFinal(ownerOutputs[lane].data);
      ownerTokens[lane].data.epoch <= laneEpochs[lane];
      ownerOutputs[lane].ready <=
          ownerTokens[lane].ready & ~laneCancelPending[lane];
    }

    final unfilteredCandidates =
        <ReadyValidInterface<_VirtualChannelRouterToken<LogicType>>>[];
    final candidateGroupSizes = <int>[];
    if (pipelineConfig.routeVcAllocation) {
      for (var input = 0; input < inputCount; input++) {
        final firstLane = input * inputVcCount;
        final requests = [
          for (var vc = 0; vc < inputVcCount; vc++)
            ownerTokens[firstLane + vc].valid,
        ];
        final routeInput =
            ReadyAndValidInterface<_VirtualChannelRouterToken<LogicType>>(
          ownerTokens[firstLane]
              .data
              .cloneTyped(name: 'route_${input}_input_token'),
        );
        final grants = switch (switchPolicy) {
          BipartiteArbiterPolicy.fixedPriority =>
            PriorityArbiter(requests, name: 'route_${input}_priority').grants,
          BipartiteArbiterPolicy.roundRobin => PolicyArbiter(
              requests,
              clk: this.clk,
              reset: this.reset,
              policy: roundRobinArbitrationPolicy,
              advanceMode: ArbitrationAdvanceMode.onAccepted,
              accepted: routeInput.accepted,
              name: 'route_${input}_round_robin',
            ).grants,
        };
        var selectedValid = Logic(name: 'route_${input}_selected_valid')
          ..gets(Const(0));
        var selectedData = ownerTokens[firstLane]
            .data
            .data
            .named('route_${input}_selected_data');
        var selectedResource = ownerTokens[firstLane].data.resource;
        var selectedLane = ownerTokens[firstLane].data.lane;
        var selectedFinal = ownerTokens[firstLane].data.finalBeat;
        var selectedEpoch = ownerTokens[firstLane].data.epoch;
        for (var vc = inputVcCount - 1; vc >= 0; vc--) {
          final lane = firstLane + vc;
          selectedValid = selectedValid | grants[vc];
          selectedData =
              mux(grants[vc], ownerTokens[lane].data.data, selectedData);
          selectedResource = mux(
            grants[vc],
            ownerTokens[lane].data.resource,
            selectedResource,
          );
          selectedLane =
              mux(grants[vc], ownerTokens[lane].data.lane, selectedLane);
          selectedFinal = mux(
            grants[vc],
            ownerTokens[lane].data.finalBeat,
            selectedFinal,
          );
          selectedEpoch =
              mux(grants[vc], ownerTokens[lane].data.epoch, selectedEpoch);
          ownerTokens[lane].ready <= grants[vc] & routeInput.ready;
        }
        routeInput.valid <= selectedValid;
        routeInput.data.data <= selectedData;
        routeInput.data.resource <= selectedResource;
        routeInput.data.lane <= selectedLane;
        routeInput.data.finalBeat <= selectedFinal;
        routeInput.data.epoch <= selectedEpoch;
        unfilteredCandidates.add(
          addPipelineSlice(routeInput, 'route_vc_pipeline_$input'),
        );
        candidateGroupSizes.add(1);
      }
    } else {
      unfilteredCandidates.addAll(ownerTokens);
      candidateGroupSizes.addAll(List.filled(inputCount, inputVcCount));
    }

    final candidates =
        <ReadyValidInterface<_VirtualChannelRouterToken<LogicType>>>[];
    final tokenDepartures = <(Logic, Logic)>[];
    for (var candidate = 0;
        candidate < unfilteredCandidates.length;
        candidate++) {
      final upstream = unfilteredCandidates[candidate];
      final downstream =
          ReadyAndValidInterface<_VirtualChannelRouterToken<LogicType>>(
        upstream.data.cloneTyped(name: 'candidate_${candidate}_token'),
      );
      final cancelled = tokenCancelled(upstream.data)
          .named('candidate_${candidate}_cancelled');
      downstream.valid <= upstream.valid & ~cancelled;
      downstream.data <= upstream.data;
      upstream.ready <= cancelled | downstream.ready;
      tokenDepartures.add((upstream.valid & cancelled, upstream.data.lane));
      candidates.add(downstream);
    }

    final switchRequestBits = <Logic>[];
    for (var candidate = 0; candidate < candidates.length; candidate++) {
      for (var output = 0; output < outputCount; output++) {
        Logic targetsOutput = Const(0);
        for (var vc = 0; vc < outputVcCount; vc++) {
          final resource = output * outputVcCount + vc;
          targetsOutput =
              targetsOutput | candidates[candidate].data.resource.eq(resource);
        }
        switchRequestBits.add(
          (candidates[candidate].valid & targetsOutput)
              .named('request_${candidate}_to_$output'),
        );
      }
    }
    final switchRequests = Logic(
      name: 'switch_requests',
      width: candidates.length * outputCount,
    );
    switchRequests <=
        switchRequestBits.reversed.toList(growable: false).concat();
    final switchCommitted = Logic(
      name: 'switch_committed',
      width: candidates.length * outputCount,
    );
    late final Logic switchGrant;
    late final Logic switchInvalidCommit;
    if (switchAllocator == VirtualChannelSwitchAllocator.iterativeISlip) {
      if (candidateGroupSizes.any((size) => size != 1)) {
        throw ArgumentError(
          'VirtualChannelSwitchAllocator.iterativeISlip requires '
          'pipelineConfig.routeVcAllocation == true or inputVcCount == 1.',
        );
      }
      final iterative = IterativeBipartiteArbiter(
        clk: this.clk,
        reset: this.reset,
        requests: switchRequests,
        committed: switchCommitted,
        inputCount: candidates.length,
        outputCount: outputCount,
        iterationCount: switchAllocatorIterations,
        policy: switchPolicy == BipartiteArbiterPolicy.fixedPriority
            ? IterativeBipartiteArbiterPolicy.fixedPriority
            : IterativeBipartiteArbiterPolicy.iSlip,
        name: 'switch_arbiter',
      );
      switchGrant = iterative.grant;
      switchInvalidCommit = iterative.invalidCommit;
    } else {
      final grouped = GroupedBipartiteArbiter(
        clk: this.clk,
        reset: this.reset,
        requests: switchRequests,
        committed: switchCommitted,
        groupSizes: candidateGroupSizes,
        outputCount: outputCount,
        policy: switchPolicy,
        name: 'switch_arbiter',
      );
      switchGrant = grouped.grant;
      switchInvalidCommit = grouped.invalidCommit;
    }

    final switchInputs = [
      for (var output = 0; output < outputCount; output++)
        ReadyAndValidInterface<_VirtualChannelRouterToken<LogicType>>(
          _VirtualChannelRouterToken<LogicType>(
            this.downstreams[output].data.data.cloneTyped(name: 'data'),
            resourceCount: outputResourceCount,
            laneCount: inputLaneCount,
            name: 'switch_${output}_token',
          ),
        ),
    ];
    for (var candidate = 0; candidate < candidates.length; candidate++) {
      Logic candidateReady = Const(0);
      for (var output = 0; output < outputCount; output++) {
        candidateReady = candidateReady |
            (switchGrant[candidate * outputCount + output] &
                switchInputs[output].ready);
      }
      candidates[candidate].ready <= candidateReady;
    }
    for (var output = 0; output < outputCount; output++) {
      var selectedValid = Logic(name: 'switch_${output}_selected_valid')
        ..gets(Const(0));
      var selectedData =
          candidates.first.data.data.named('switch_${output}_selected_data');
      var selectedResource = candidates.first.data.resource;
      var selectedLane = candidates.first.data.lane;
      var selectedFinal = candidates.first.data.finalBeat;
      var selectedEpoch = candidates.first.data.epoch;
      for (var candidate = candidates.length - 1; candidate >= 0; candidate--) {
        final granted = switchGrant[candidate * outputCount + output];
        selectedValid = selectedValid | granted;
        selectedData =
            mux(granted, candidates[candidate].data.data, selectedData);
        selectedResource = mux(
          granted,
          candidates[candidate].data.resource,
          selectedResource,
        );
        selectedLane =
            mux(granted, candidates[candidate].data.lane, selectedLane);
        selectedFinal = mux(
          granted,
          candidates[candidate].data.finalBeat,
          selectedFinal,
        );
        selectedEpoch =
            mux(granted, candidates[candidate].data.epoch, selectedEpoch);
      }
      switchInputs[output].valid <= selectedValid;
      switchInputs[output].data.data <= selectedData;
      switchInputs[output].data.resource <= selectedResource;
      switchInputs[output].data.lane <= selectedLane;
      switchInputs[output].data.finalBeat <= selectedFinal;
      switchInputs[output].data.epoch <= selectedEpoch;
    }

    final switchOutputs = [
      for (var output = 0; output < outputCount; output++)
        if (pipelineConfig.switchAllocation)
          addPipelineSlice(
            switchInputs[output],
            'switch_pipeline_$output',
          )
        else
          switchInputs[output],
    ];
    final traversalOutputs = [
      for (var output = 0; output < outputCount; output++)
        if (pipelineConfig.traversal)
          addPipelineSlice(
            switchOutputs[output],
            'traversal_pipeline_$output',
          )
        else
          switchOutputs[output],
    ];
    final creditInputs =
        <ReadyValidInterface<_VirtualChannelRouterToken<LogicType>>>[];
    for (var output = 0; output < outputCount; output++) {
      final upstream = retainOutput
          ? addPipelineSlice(traversalOutputs[output], 'offer_$output')
          : traversalOutputs[output];
      final downstream =
          ReadyAndValidInterface<_VirtualChannelRouterToken<LogicType>>(
        upstream.data.cloneTyped(name: 'egress_${output}_token'),
      );
      final cancelled =
          (tokenCancelled(upstream.data) & ~(heldOutputs?[output] ?? Const(0)))
              .named('egress_${output}_cancelled');
      downstream.valid <= upstream.valid & ~cancelled;
      downstream.data <= upstream.data;
      upstream.ready <= cancelled | downstream.ready;
      tokenDepartures.add((upstream.valid & cancelled, upstream.data.lane));
      creditInputs.add(downstream);
    }
    final creditLimited = <Logic>[];
    final egressAccepted = <Logic>[];
    final egressTokens = <_VirtualChannelRouterToken<LogicType>>[];
    for (var output = 0; output < outputCount; output++) {
      final firstResource = output * outputVcCount;
      final creditOutput =
          ReadyAndValidInterface<_VirtualChannelRouterToken<LogicType>>(
        creditInputs[output].data.cloneTyped(name: 'credit_${output}_token'),
      );
      final gate =
          ReadyValidMultiPoolCreditGate<_VirtualChannelRouterToken<LogicType>>(
        clk: this.clk,
        reset: this.reset,
        upstream: creditInputs[output],
        downstream: creditOutput,
        requirementGenerator: (data) => [
          for (var vc = 0; vc < outputVcCount; vc++)
            mux(
              data.resource.eq(firstResource + vc),
              Logic.from(Const(1)),
              Logic.from(Const(0)),
            ),
        ],
        maximumCredits: maximumOutputVcCredits.sublist(
          firstResource,
          firstResource + outputVcCount,
        ),
        initialCredits: initialOutputVcCredits.sublist(
          firstResource,
          firstResource + outputVcCount,
        ),
        creditReturnCounts: localCreditReturns.sublist(
          firstResource,
          firstResource + outputVcCount,
        ),
        name: 'output_${output}_credit_gate',
      );
      creditLimited.add(gate.creditLimited);
      this.downstreams[output].valid <= creditOutput.valid;
      this.downstreams[output].data.data <= creditOutput.data.data;
      Logic localVc = Const(0, width: max(1, outputVcCount.log2Ceil));
      for (var vc = outputVcCount - 1; vc >= 0; vc--) {
        localVc = mux(
          creditOutput.data.resource.eq(firstResource + vc),
          Const(vc, width: localVc.width),
          localVc,
        );
      }
      this.downstreams[output].data.pool <= localVc;
      creditOutput.ready <= this.downstreams[output].ready;
      egressAccepted.add(this.downstreams[output].accepted);
      egressTokens.add(creditOutput.data);
      tokenDepartures
          .add((this.downstreams[output].accepted, creditOutput.data.lane));
    }
    creditLimitedOutputs <= creditLimited.rconcat();
    for (var lane = 0; lane < inputLaneCount; lane++) {
      Logic completed = Const(0);
      for (var output = 0; output < outputCount; output++) {
        completed = completed |
            (egressAccepted[output] &
                egressTokens[output].finalBeat &
                egressTokens[output].lane.eq(lane));
      }
      completionByLane[lane] <= (recovery == null ? completed : Const(0));
    }

    final nextLaneInFlight = <Logic>[];
    for (var lane = 0; lane < inputLaneCount; lane++) {
      var next = laneInFlight[lane] +
          ownerHeads[lane].accepted.zeroExtend(inFlightWidth);
      for (final (departed, tokenLane) in tokenDepartures) {
        next = next - (departed & tokenLane.eq(lane)).zeroExtend(inFlightWidth);
      }
      nextLaneInFlight.add(next);
    }
    Sequential(
      this.clk,
      reset: this.reset | this.flush,
      resetValues: {for (final count in laneInFlight) count: 0},
      [
        for (var lane = 0; lane < inputLaneCount; lane++)
          laneInFlight[lane] < nextLaneInFlight[lane],
      ],
    );

    final committedBits = <Logic>[];
    for (var candidate = 0; candidate < candidates.length; candidate++) {
      for (var output = 0; output < outputCount; output++) {
        committedBits.add(
          (switchGrant[candidate * outputCount + output] &
                  switchInputs[output].accepted)
              .named('committed_${candidate}_to_$output'),
        );
      }
    }
    switchCommitted <= committedBits.reversed.toList(growable: false).concat();
    invalidSwitchCommit <= switchInvalidCommit;
  }
}
