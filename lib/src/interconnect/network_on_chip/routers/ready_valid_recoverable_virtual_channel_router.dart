// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_recoverable_virtual_channel_router.dart
// Typed virtual-channel links and hop-by-hop packet recovery.
//
// 2026 December 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

part of 'ready_valid_virtual_channel_router.dart';

/// An input-buffered router with hop-by-hop packet completion and abort.
///
/// Uses the [ReadyValidVirtualChannelRouter] datapath with one live packet per
/// VC. Each link has typed flits, in-band fences, and handshaken control.
/// Abort discards retained flits and unoffered tokens only for the target VC.
/// Output ownership remains reserved through downstream completion and any
/// outstanding abort resolution, until the upstream completion transfers.
/// Credits still debit external flits and return on actual slot release.
///
/// For each VC, the sender starts at generation zero. It sends a fence only
/// after a positive resolution, and toggles generation after receiving the
/// packet completion and any outstanding abort resolution. The controller
/// retains a stalled data offer; a fence does not spend data credit. If
/// neither switch nor traversal is registered, an output slice supplies the
/// retention boundary. Reset must be coordinated with peers and link buffers.
/// {@category Interconnect}
class ReadyValidRecoverableVirtualChannelRouter<Flit extends Logic>
    extends Module {
  /// Input links; the router consumes forward beats and abort requests.
  late final List<VirtualChannelRecoveryLink<Flit>> upstreams;

  /// Output links; the router consumes completions and abort resolutions.
  late final List<VirtualChannelRecoveryLink<Flit>> downstreams;

  /// Retained input slots per VC, flattened in input-major order.
  late final List<Logic> inputVcOccupancies;

  /// One bit per input VC whose forward or discarded head freed a slot.
  Logic get inputVcDequeued => output('inputVcDequeued');

  /// Input VCs quarantined by a granted abort, in input-major order.
  Logic get abortingInputVcs => output('abortingInputVcs');

  /// Allocated output resources, in output-major VC order.
  Logic get allocatedOutputVcs => output('allocatedOutputVcs');

  /// One bit per data output stalled by its credit balance.
  Logic get creditLimitedOutputs => output('creditLimitedOutputs');

  /// Invalid VC indices, unexpected fences or malformed data framing.
  Logic get invalidInputLinks => output('invalidInputLinks');

  /// One bit per output link that supplied an unmatched or unexpected reply.
  ///
  /// An invalid reply is consumed without updating packet state.
  Logic get invalidReplies => output('invalidReplies');

  /// One bit per input with an illegal shared-storage dequeue commit.
  Logic get invalidInputStorageCommit => output('invalidInputStorageCommit');

  /// Input VCs whose first beat has no legal output candidate.
  Logic get noRouteCandidate => output('noRouteCandidate');

  /// Invalid or duplicate output-resource release or illegal switch commit.
  Logic get invalidDatapathCommit => output('invalidDatapathCommit');

  /// Creates a router on ordered, same-clock forward links.
  ///
  /// `inputVcDepth` is the depth per private queue or the total number of
  /// shared slots per physical input. Each `creditReturnCounts` array holds
  /// the counts returned to one physical output, indexed by its output VC.
  /// `maximumOutputVcCredits` and `initialOutputVcCredits` are output-major.
  ReadyValidRecoverableVirtualChannelRouter({
    required Logic clk,
    required Logic reset,
    required List<VirtualChannelRecoveryLink<Flit>> upstreams,
    required List<VirtualChannelRecoveryLink<Flit>> downstreams,
    required List<LogicArray> creditReturnCounts,
    required int inputVcDepth,
    required List<int> maximumOutputVcCredits,
    required List<int> initialOutputVcCredits,
    required ReadyValidRouteCandidateGenerator<Flit> routeCandidateGenerator,
    required TransactionStartPredicate<Flit> isFirst,
    required TransactionCompletionPredicate<Flit> isFinal,
    VirtualChannelInputBufferOrganization inputBufferOrganization =
        VirtualChannelInputBufferOrganization.privateQueues,
    BipartiteArbiterPolicy switchPolicy = BipartiteArbiterPolicy.roundRobin,
    VirtualChannelRouterPipelineConfig pipelineConfig =
        const VirtualChannelRouterPipelineConfig(),
    super.name = 'ready_valid_recoverable_virtual_channel_router',
  }) : super(
          definitionName: 'ReadyValidRecoverableVirtualChannelRouter_'
              'I${upstreams.length}_O${downstreams.length}_D${inputVcDepth}_'
              '${inputBufferOrganization.name}_${switchPolicy.name}_'
              'P${pipelineConfig.routeVcAllocation ? 1 : 0}'
              '${pipelineConfig.switchAllocation ? 1 : 0}'
              '${pipelineConfig.traversal ? 1 : 0}_'
              '${payloadShapesIdentity([
                for (final link in [...upstreams, ...downstreams]) ...[
                  link.forward.data,
                  link.abortRequests.data,
                  link.completions.data,
                ],
                ...creditReturnCounts,
              ])}',
        ) {
    if (upstreams.isEmpty || downstreams.isEmpty) {
      throw ArgumentError('Provide at least one input and output link.');
    }
    final inputVcCount = upstreams.first.forward.data.poolCount;
    final outputVcCount = downstreams.first.forward.data.poolCount;
    bool matches(VirtualChannelRecoveryLink<Flit> link, int count) =>
        link.forward.data.poolCount == count &&
        link.abortRequests.data.vcCount == count &&
        link.completions.data.vcCount == count;
    if (upstreams.any((link) => !matches(link, inputVcCount)) ||
        downstreams.any((link) => !matches(link, outputVcCount))) {
      throw ArgumentError('Data and control VC counts must agree per link '
          'and across links in the same direction.');
    }
    if (creditReturnCounts.length != downstreams.length ||
        creditReturnCounts.any((counts) =>
            counts.dimensions.length != 1 ||
            counts.dimensions.single != outputVcCount ||
            counts.elementWidth < 1)) {
      throw ArgumentError('Provide one array of counted returns per output '
          'with one element per VC.');
    }
    final inputCount = upstreams.length;
    final outputCount = downstreams.length;
    final laneCount = inputCount * inputVcCount;
    final resourceCount = outputCount * outputVcCount;
    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);
    VirtualChannelRecoveryLink<Flit> register(
            VirtualChannelRecoveryLink<Flit> link,
            PairRole role,
            String prefix) =>
        (
          forward: addPairInterface(link.forward, role,
              uniquify: (port) => '${prefix}_forward_$port'),
          abortRequests: addPairInterface(link.abortRequests, role,
              uniquify: (port) => '${prefix}_abort_$port'),
          completions: addPairInterface(link.completions,
              role == PairRole.consumer ? PairRole.provider : PairRole.consumer,
              uniquify: (port) => '${prefix}_completion_$port'),
        );
    this.upstreams = List.unmodifiable([
      for (var input = 0; input < inputCount; input++)
        register(upstreams[input], PairRole.consumer, 'input$input'),
    ]);
    this.downstreams = List.unmodifiable([
      for (var output = 0; output < outputCount; output++)
        register(downstreams[output], PairRole.provider, 'output$output'),
    ]);
    final returns = [
      for (var output = 0; output < outputCount; output++)
        addTypedInput('creditReturnCounts$output', creditReturnCounts[output]),
    ];
    final dataInputs = [
      for (final link in this.upstreams)
        ReadyAndValidInterface(PoolRequest(
            link.forward.data.data.data.cloneTyped(),
            poolCount: inputVcCount)),
    ];
    final dataOutputs = [
      for (final link in this.downstreams)
        IrrevocableReadyValidInterface(PoolRequest(
            link.forward.data.data.data.cloneTyped(),
            poolCount: outputVcCount)),
    ];
    final recovering = Logic(name: '${name}_recovering', width: laneCount);
    final retire = Logic(name: '${name}_retire', width: laneCount);
    final held = Logic(name: '${name}_held_outputs', width: outputCount);
    final shared = inputBufferOrganization ==
        VirtualChannelInputBufferOrganization.sharedCachedHeads;
    final datapath = ReadyValidVirtualChannelRouter<Flit>._(
      clk: clock,
      reset: rst,
      upstreams: dataInputs,
      downstreams: dataOutputs,
      creditReturnCounts: [
        for (final output in returns) ...output.elements,
      ],
      inputVcCount: inputVcCount,
      outputVcCount: outputVcCount,
      inputVcDepth: inputVcDepth,
      maximumOutputVcCredits: maximumOutputVcCredits,
      initialOutputVcCredits: initialOutputVcCredits,
      routeCandidateGenerator: routeCandidateGenerator,
      isFirst: isFirst,
      isFinal: isFinal,
      requestedInputStorageLatency: shared ? 0 : 1,
      inputOutputBufferDepth: shared ? 0 : 1,
      inputStorageImplementation:
          readyValidPortableStorageQueueImplementation<Flit>(),
      sharedInputStorageImplementation:
          shared ? readyValidCachedHeadSharedMultiQueueFunctor<Flit>() : null,
      inputBufferOrganization: inputBufferOrganization,
      switchPolicy: switchPolicy,
      pipelineConfig: pipelineConfig,
      recovery: _VirtualChannelRecoveryHooks(recovering, retire, held),
      name: '${name}_datapath',
    );
    final owns = [
      for (var resource = 0; resource < resourceCount; resource++)
        [
          for (var lane = 0; lane < laneCount; lane++)
            datapath._ownershipActive[lane] &
                datapath._resourceByLane.elements[lane].eq(resource),
        ].rconcat(),
    ];
    final fenced = Logic(name: '${name}_fenced', width: laneCount);
    final transmitters = [
      for (var output = 0; output < outputCount; output++)
        _VirtualChannelRecoveryOutput<Flit>(
          clk: clock,
          reset: rst,
          data: dataOutputs[output],
          link: this.downstreams[output],
          abort: [
            for (var vc = 0; vc < outputVcCount; vc++)
              (owns[output * outputVcCount + vc] & recovering).or(),
          ].rconcat(),
          fenceReady: [
            for (var vc = 0; vc < outputVcCount; vc++)
              (owns[output * outputVcCount + vc] & fenced & ~datapath._inFlight)
                  .or(),
          ].rconcat(),
          retire: [
            for (var vc = 0; vc < outputVcCount; vc++)
              (owns[output * outputVcCount + vc] & retire).or(),
          ].rconcat(),
          isFinal: isFinal,
          name: '${name}_output_$output',
        ),
    ];
    held <= transmitters.map((output) => output.dataHeld).toList().rconcat();
    final peerStarted =
        transmitters.map((output) => output.peerStarted).toList().rconcat();
    final settled =
        transmitters.map((output) => output.settled).toList().rconcat();
    final aborted =
        transmitters.map((output) => output.aborted).toList().rconcat();
    final finishReady = <Logic>[];
    final finishAborted = <Logic>[];
    for (var lane = 0; lane < laneCount; lane++) {
      final resources = [for (final owner in owns) owner[lane]].rconcat();
      final hasPeer = (resources & peerStarted).or();
      final locallyDrained =
          datapath.inputVcOccupancies[lane].eq(0) & ~datapath._inFlight[lane];
      finishReady.add(
        ((resources & settled).or() | (recovering[lane] & ~hasPeer)) &
            (~recovering[lane] | locallyDrained),
      );
      finishAborted.add(~hasPeer | (resources & aborted).or());
    }
    final receivers = <VirtualChannelRecoveryInput<Flit>>[];
    for (var input = 0; input < inputCount; input++) {
      final link = this.upstreams[input];
      final data = dataInputs[input];
      final start = input * inputVcCount;
      final end = start + inputVcCount;
      final receiver = VirtualChannelRecoveryInput<Flit>(
        clk: clock,
        reset: rst,
        inputValid: link.forward.valid,
        inputBeat: link.forward.data,
        takeData: data.ready,
        abortValid: link.abortRequests.valid,
        abortRequest: link.abortRequests.data,
        takeReply: link.completions.ready,
        finishReady: finishReady.sublist(start, end).rconcat(),
        finishAborted: finishAborted.sublist(start, end).rconcat(),
        isFirst: isFirst,
        isFinal: isFinal,
        name: '${name}_input_$input',
      );
      link.forward.ready <= receiver.inputReady;
      data.valid <= receiver.dataValid;
      data.data.pool <= link.forward.data.pool;
      data.data.data <= link.forward.data.data.data;
      link.abortRequests.ready <= receiver.abortReady;
      link.completions.valid <= receiver.replyValid;
      link.completions.data <= receiver.reply;
      receivers.add(receiver);
    }
    recovering <= receivers.map((input) => input.aborting).toList().rconcat();
    fenced <= receivers.map((input) => input.fenced).toList().rconcat();
    retire <=
        receivers.map((input) => input.completionTaken).toList().rconcat();

    inputVcOccupancies = List.unmodifiable([
      for (var lane = 0; lane < laneCount; lane++)
        addOutput('inputVcOccupancy$lane',
            width: datapath.inputVcOccupancies[lane].width)
          ..gets(datapath.inputVcOccupancies[lane]),
    ]);
    addOutput('abortingInputVcs', width: laneCount) <= recovering;
    addOutput('invalidInputLinks', width: inputCount) <=
        [
          for (final input in receivers)
            input.invalidInputVc | input.invalidAbortVc | input.invalidFraming,
        ].rconcat();
    addOutput('invalidReplies', width: outputCount) <=
        transmitters.map((output) => output.invalidReply).toList().rconcat();
    addOutput('invalidDatapathCommit') <=
        datapath.invalidOutputVcRelease.or() |
            datapath.duplicateOutputVcRelease.or() |
            datapath.invalidSwitchCommit.or();
    for (final port in [
      datapath.inputVcDequeued,
      datapath.allocatedOutputVcs,
      datapath.creditLimitedOutputs,
      datapath.invalidInputStorageCommit,
      datapath.noRouteCandidate,
    ]) {
      addOutput(port.name, width: port.width) <= port;
    }
  }
}

class _VirtualChannelRecoveryOutput<Flit extends Logic> extends Module {
  Logic get dataHeld => output('dataHeld');
  Logic get peerStarted => output('peerStarted');
  Logic get settled => output('settled');
  Logic get aborted => output('aborted');
  Logic get invalidReply => output('invalidReply');

  _VirtualChannelRecoveryOutput({
    required Logic clk,
    required Logic reset,
    required IrrevocableReadyValidInterface<PoolRequest<Flit>> data,
    required VirtualChannelRecoveryLink<Flit> link,
    required Logic abort,
    required Logic fenceReady,
    required Logic retire,
    required TransactionCompletionPredicate<Flit> isFinal,
    required super.name,
  }) : super(
          definitionName: 'VirtualChannelRecoveryOutput_'
              '${payloadShapesIdentity([
                data.data,
                link.forward.data,
                link.abortRequests.data,
                link.completions.data,
              ])}',
        ) {
    final count = data.data.poolCount;
    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);
    final wantAbort = addInput('abort', abort, width: count);
    final canFence = addInput('fenceReady', fenceReady, width: count);
    final release = addInput('retire', retire, width: count);
    final flits = addPairInterface(data, PairRole.consumer,
        uniquify: (port) => 'flit_$port');
    final forward = addPairInterface(link.forward, PairRole.provider,
        uniquify: (port) => 'forward_$port');
    final requests = addPairInterface(link.abortRequests, PairRole.provider,
        uniquify: (port) => 'abort_$port');
    final replies = addPairInterface(link.completions, PairRole.consumer,
        uniquify: (port) => 'reply_$port');
    addOutput('dataHeld');
    addOutput('peerStarted', width: count);
    addOutput('settled', width: count);
    addOutput('aborted', width: count);
    addOutput('invalidReply');
    List<Logic> bits(String field) => [
          for (var vc = 0; vc < count; vc++)
            Logic(name: '${name}_${field}_$vc'),
        ];
    final generations = bits('generation');
    final flitOffered = bits('flit_offered');
    final tailSent = bits('tail_sent');
    final issued = bits('issued');
    final resolved = bits('resolved');
    final granted = bits('granted');
    final fenceSent = bits('fence_sent');
    final done = bits('done');
    final outcome = bits('aborted');

    final offers = [
      for (var vc = 0; vc < count; vc++)
        ReadyAndValidInterface(VirtualChannelAbortRequest(vcCount: count)),
    ];
    for (var vc = 0; vc < count; vc++) {
      offers[vc].valid <=
          wantAbort[vc] & flitOffered[vc] & ~issued[vc] & ~done[vc] & ~rst;
      offers[vc].data.vc <= Const(vc, width: offers[vc].data.vc.width);
      offers[vc].data.generation <= generations[vc];
    }
    final selected = ReadyAndValidInterface(requests.data.cloneTyped());
    ReadyValidRoundRobinMux<VirtualChannelAbortRequest>(
      clk: clock,
      reset: rst,
      upstreams: offers,
      downstream: selected,
      name: '${name}_abort_mux',
    );
    ReadyValidRegisterSlice<VirtualChannelAbortRequest>(
      clk: clock,
      reset: rst,
      upstream: selected,
      downstream: requests,
      name: '${name}_abort_queue',
    );

    final heldData = Logic(name: '${name}_hold_data');
    final heldFence = Logic(name: '${name}_hold_fence');
    final heldVc =
        Logic(name: '${name}_held_vc', width: forward.data.pool.width);
    final fenceTaken = Logic(name: '${name}_fence_taken');
    final fenceGrants = PolicyArbiter(
      [
        for (var vc = 0; vc < count; vc++)
          mux(heldFence, heldVc.eq(vc),
              canFence[vc] & granted[vc] & ~fenceSent[vc]),
      ],
      clk: clock,
      reset: rst,
      policy: roundRobinArbitrationPolicy,
      advanceMode: ArbitrationAdvanceMode.onAccepted,
      accepted: fenceTaken,
      name: '${name}_fence_arbiter',
    ).grants;
    final offerFence = fenceGrants.rconcat().or() & ~heldData;
    Logic fenceVc = Const(0, width: heldVc.width);
    for (var vc = 0; vc < count; vc++) {
      fenceVc = mux(fenceGrants[vc], Const(vc, width: heldVc.width), fenceVc);
    }
    forward.valid <= (offerFence | flits.valid) & ~rst;
    forward.data.pool <= mux(offerFence, fenceVc, flits.data.pool);
    forward.data.data.isFence <= offerFence;
    forward.data.data.data <=
        mux(offerFence, Const(0, width: flits.data.data.width),
            flits.data.data);
    flits.ready <= forward.ready & ~offerFence & ~rst;
    fenceTaken <= forward.accepted & offerFence;
    dataHeld <= heldData;

    final isResolution = replies.data.isAbortResolution;
    final validReply = <Logic>[];
    for (var vc = 0; vc < count; vc++) {
      validReply.add(replies.data.vc.eq(vc) &
          replies.data.generation.eq(generations[vc]) &
          mux(
            isResolution,
            issued[vc] &
                ~resolved[vc] &
                mux(replies.data.aborted, ~done[vc], tailSent[vc]),
            ~done[vc] &
                (fenceSent[vc] |
                    (tailSent[vc] & ~granted[vc] & ~replies.data.aborted)),
          ));
    }
    replies.ready <= ~rst;
    invalidReply <= replies.accepted & ~validReply.rconcat().or();
    peerStarted <= flitOffered.rconcat();
    settled <=
        [
          for (var vc = 0; vc < count; vc++)
            done[vc] & (~issued[vc] | resolved[vc]),
        ].rconcat();
    aborted <= outcome.rconcat();

    final last = isFinal(flits.data.data);
    if (last.width != 1) {
      throw ArgumentError('isFinal must return one bit.');
    }
    final packetBits = [
      flitOffered,
      tailSent,
      issued,
      resolved,
      granted,
      fenceSent,
      done,
      outcome,
    ];
    Sequential(clock, reset: rst, resetValues: {
      heldData: 0,
      heldFence: 0,
      heldVc: 0,
      for (final bit in [...packetBits.expand((bits) => bits), ...generations])
        bit: 0,
    }, [
      heldData < (forward.valid & ~offerFence & ~forward.ready),
      heldFence < (forward.valid & offerFence & ~forward.ready),
      If(offerFence, then: [heldVc < fenceVc]),
      for (var vc = 0; vc < count; vc++) ...[
        If(forward.valid & ~offerFence & flits.data.pool.eq(vc), then: [
          flitOffered[vc] < 1,
          If(flits.accepted & last, then: [tailSent[vc] < 1]),
        ]),
        If(offers[vc].accepted, then: [issued[vc] < 1]),
        If(fenceTaken & fenceGrants[vc], then: [fenceSent[vc] < 1]),
        If(replies.accepted & validReply[vc], then: [
          If(isResolution, then: [
            resolved[vc] < 1,
            granted[vc] < replies.data.aborted,
          ], orElse: [
            done[vc] < 1,
            outcome[vc] < replies.data.aborted,
          ]),
        ]),
        If(release[vc], then: [
          for (final field in packetBits) field[vc] < 0,
          generations[vc] < (generations[vc] ^ flitOffered[vc]),
        ]),
      ],
    ]);
  }
}
