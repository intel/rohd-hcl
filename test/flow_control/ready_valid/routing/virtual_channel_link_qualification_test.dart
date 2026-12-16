// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// virtual_channel_link_qualification_test.dart
// Exercises a two-router link with slot-based credit returns.
//
// 2026 December 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart' show SimCompare, Vector;
import 'package:test/test.dart';

class _TerminalParent extends Module {
  late final ReadyValidVirtualChannelRecoveryEndpoint<Logic> endpoint;

  _TerminalParent({
    required Logic clk,
    required Logic reset,
    required IrrevocableReadyValidInterface<
            PoolRequest<VirtualChannelLinkBeat<Logic>>>
        upstream,
    required ReadyValidInterface<PoolRequest<Logic>> downstream,
    required ReadyValidInterface<VirtualChannelAbortRequest> requests,
    required ReadyValidInterface<VirtualChannelCompletion> completions,
  }) : super(name: 'terminal_parent') {
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localUpstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'input_$original');
    final localDownstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'output_$original');
    final localRequests = addPairInterface(requests, PairRole.consumer,
        uniquify: (original) => 'request_$original');
    final localCompletions = addPairInterface(completions, PairRole.provider,
        uniquify: (original) => 'completion_$original');
    endpoint = ReadyValidVirtualChannelRecoveryEndpoint<Logic>(
      clk: localClk,
      reset: localReset,
      upstream: localUpstream,
      downstream: localDownstream,
      abortRequests: localRequests,
      completion: localCompletions,
      isFirst: (flit) => flit[8],
      isFinal: (flit) => flit[9],
    );
    addOutput('released', width: upstream.data.poolCount) <=
        endpoint.inputVcReleased;
  }
}

class _RouterLink extends Module {
  late final ReadyValidVirtualChannelRouter<Logic> sender;
  late final ReadyValidVirtualChannelRouter<Logic> receiver;
  late final ReadyValidInterface<PoolRequest<Logic>> link;

  _RouterLink({
    required Logic clk,
    required Logic reset,
    required Logic flush,
    required ReadyValidInterface<PoolRequest<Logic>> upstream,
    required ReadyValidInterface<PoolRequest<Logic>> downstream,
    required bool shared,
    required bool pipelined,
    bool senderShared = false,
    VirtualChannelRouterPipelineConfig? pipelineConfig,
    int returnLatency = 0,
    Logic? cancel,
    Logic? returnEnable,
  }) : super(name: 'router_link') {
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localFlush = addInput('flush', flush);
    final localCancel = cancel == null
        ? Const(0, width: 2)
        : addInput('cancel', cancel, width: 2);
    final localUpstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'input_$original');
    final localDownstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'output_$original');
    link = ReadyAndValidInterface(PoolRequest(Logic(width: 10), poolCount: 2));
    final returns = [Logic(name: 'return0'), Logic(name: 'return1')];
    final pipeline = pipelineConfig ??
        VirtualChannelRouterPipelineConfig(
          routeVcAllocation: pipelined,
          switchAllocation: pipelined,
          traversal: pipelined,
        );
    receiver = shared
        ? ReadyValidVirtualChannelRouter<Logic>.sharedCachedHeads(
            clk: localClk,
            reset: localReset,
            flush: localFlush,
            upstreams: [link],
            downstreams: [localDownstream],
            creditReturnCounts: [Const(0, width: 3), Const(0, width: 3)],
            inputVcCount: 2,
            outputVcCount: 2,
            inputCapacity: 2,
            maximumOutputVcCredits: const [4, 4],
            initialOutputVcCredits: const [4, 4],
            routeCandidateGenerator: (_) => Const(1),
            isFirst: (flit) => flit[8],
            isFinal: (flit) => flit[9],
            pipelineConfig: pipeline,
            name: 'receiver',
          )
        : ReadyValidVirtualChannelRouter<Logic>(
            clk: localClk,
            reset: localReset,
            flush: localFlush,
            upstreams: [link],
            downstreams: [localDownstream],
            creditReturnCounts: [Const(0, width: 3), Const(0, width: 3)],
            inputVcCount: 2,
            outputVcCount: 2,
            inputVcDepth: 2,
            maximumOutputVcCredits: const [4, 4],
            initialOutputVcCredits: const [4, 4],
            routeCandidateGenerator: (_) => Const(1),
            isFirst: (flit) => flit[8],
            isFinal: (flit) => flit[9],
            pipelineConfig: pipeline,
            name: 'receiver',
          );
    var returned = receiver.inputVcDequeued;
    Logic pending = Const(0, width: 2);
    Logic returnOverflow = Const(0, width: 2);
    if (returnEnable != null) {
      if (returnLatency != 0) {
        throw ArgumentError('Use either a fixed delay or a coalesced return.');
      }
      final localEnable = addInput('returnEnable', returnEnable);
      final coalescers = [
        for (var vc = 0; vc < 2; vc++)
          CreditReturnCoalescer(
            clk: localClk,
            reset: localReset,
            creditReturned: receiver.inputVcDequeued[vc],
            maximumPending: 1,
            maximumBatch: 1,
            releaseReady: localEnable,
            name: 'returnCoalescer$vc',
          ),
      ];
      returned = [
        for (final coalescer in coalescers)
          coalescer.releaseValid & localEnable,
      ].rconcat();
      pending =
          [for (final coalescer in coalescers) coalescer.pending].rconcat();
      returnOverflow =
          [for (final coalescer in coalescers) coalescer.overflow].rconcat();
    } else if (returnLatency > 0) {
      final source = ValidOnlyInterface(Logic(name: 'releaseBits', width: 2));
      final delayed = ValidOnlyInterface(Logic(name: 'delayedBits', width: 2));
      source.valid <= Const(1);
      source.data <= receiver.inputVcDequeued;
      ValidOnlyDelay<Logic>(
        clk: localClk,
        reset: localReset,
        upstream: source,
        downstream: delayed,
        latency: returnLatency,
      );
      returned = mux(delayed.valid, delayed.data, Const(0, width: 2));
    }
    for (var vc = 0; vc < 2; vc++) {
      returns[vc] <= returned[vc];
    }
    sender = senderShared
        ? ReadyValidVirtualChannelRouter<Logic>.sharedCachedHeads(
            clk: localClk,
            reset: localReset,
            flush: localFlush,
            upstreams: [localUpstream],
            downstreams: [link],
            creditReturnCounts: returns,
            inputVcCount: 2,
            outputVcCount: 2,
            inputCapacity: 8,
            maximumOutputVcCredits: const [1, 1],
            initialOutputVcCredits: const [1, 1],
            routeCandidateGenerator: (_) => Const(1),
            isFirst: (flit) => flit[8],
            isFinal: (flit) => flit[9],
            pipelineConfig: pipeline,
            cancelInputVcs: localCancel,
            name: 'sender',
          )
        : ReadyValidVirtualChannelRouter<Logic>(
            clk: localClk,
            reset: localReset,
            flush: localFlush,
            upstreams: [localUpstream],
            downstreams: [link],
            creditReturnCounts: returns,
            inputVcCount: 2,
            outputVcCount: 2,
            inputVcDepth: 4,
            maximumOutputVcCredits: const [1, 1],
            initialOutputVcCredits: const [1, 1],
            routeCandidateGenerator: (_) => Const(1),
            isFirst: (flit) => flit[8],
            isFinal: (flit) => flit[9],
            pipelineConfig: pipeline,
            cancelInputVcs: localCancel,
            name: 'sender',
          );
    addOutput('released', width: 2) <= receiver.inputVcDequeued;
    addOutput('returned', width: 2) <= returned;
    addOutput('returnPending', width: 2) <= pending;
    addOutput('returnOverflow', width: 2) <= returnOverflow;
    addOutput('allocated', width: 2) <= sender.allocatedOutputVcs;
    addOutput('cancelPending', width: 2) <= sender.cancelPendingInputVcs;
    addOutput('linkAccepted') <= link.accepted;
    addOutput('linkData', width: 10) <= link.data.data;
    addOutput('receiverAllocated', width: 2) <= receiver.allocatedOutputVcs;
    addOutput('limited') <= sender.creditLimitedOutputs;
    addOutput('invalidStorage') <= receiver.invalidInputStorageCommit;
    addOutput('senderOccupancy0', width: sender.inputVcOccupancies[0].width) <=
        sender.inputVcOccupancies[0];
    addOutput('senderOccupancy1', width: sender.inputVcOccupancies[1].width) <=
        sender.inputVcOccupancies[1];
    for (var vc = 0; vc < 2; vc++) {
      addOutput('occupancy$vc', width: receiver.inputVcOccupancies[vc].width) <=
          receiver.inputVcOccupancies[vc];
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  test('typed recovery payloads retain semantic shape', () {
    final request = VirtualChannelAbortRequest(vcCount: 3);
    final completion = VirtualChannelCompletion(vcCount: 3);
    final beat = VirtualChannelLinkBeat(
      LogicStructure([
        Logic(name: 'upper', width: 4),
        Logic(name: 'lower', width: 4),
      ], name: 'flit'),
    );
    final otherBeat = VirtualChannelLinkBeat(
      LogicStructure([
        Logic(name: 'upper', width: 3),
        Logic(name: 'lower', width: 5),
      ], name: 'flit'),
    );
    expect(sameRohdPayloadShape(request, request.clone()), isTrue);
    expect(sameRohdPayloadShape(completion, completion.clone()), isTrue);
    expect(sameRohdPayloadShape(beat, beat.clone()), isTrue);
    expect(
      rohdPayloadsCompatible([request, VirtualChannelAbortRequest(vcCount: 4)]),
      isFalse,
    );
    expect(
      rohdPayloadsCompatible([
        VirtualChannelAbortRequest(vcCount: 8),
        VirtualChannelCompletion(vcCount: 2),
      ]),
      isFalse,
    );
    expect(rohdPayloadsCompatible([beat, otherBeat]), isFalse);
    expect(() => VirtualChannelAbortRequest(vcCount: 0), throwsArgumentError);
    expect(() => VirtualChannelCompletion(vcCount: 0), throwsArgumentError);
  });

  test('typed flits and fences retain VC and order under stalls', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final payload = PoolRequest(
      VirtualChannelLinkBeat(Logic(name: 'flit', width: 8)),
      poolCount: 2,
    );
    final upstream = ReadyAndValidInterface(payload);
    final downstream = ReadyAndValidInterface(payload.clone());
    final queue = ReadyValidQueue<PoolRequest<VirtualChannelLinkBeat<Logic>>>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      depth: 3,
    );
    await queue.build();
    SimCompare.checkIverilogVector(queue, [], buildOnly: true);
    unawaited(Simulator.run());
    reset.inject(1);
    upstream.valid.inject(0);
    upstream.data.pool.inject(0);
    upstream.data.data.isFence.inject(0);
    upstream.data.data.data.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    final offered = [(0, 0, 0x11), (0, 1, 0), (1, 0, 0x33)];
    final received = <(int, int, int)>[];
    var sent = 0;
    for (var cycle = 0; cycle < 30; cycle++) {
      await clk.nextNegedge;
      upstream.valid.inject(sent < offered.length ? 1 : 0);
      if (sent < offered.length) {
        upstream.data.pool.inject(offered[sent].$1);
        upstream.data.data.isFence.inject(offered[sent].$2);
        upstream.data.data.data.inject(offered[sent].$3);
      }
      downstream.ready.inject(cycle < 8 ? 0 : 1);
      await Simulator.tick();
      if (upstream.accepted.value == LogicValue.one) {
        sent++;
      }
      if (downstream.accepted.value == LogicValue.one) {
        received.add((
          downstream.data.pool.value.toInt(),
          downstream.data.data.isFence.value.toInt(),
          downstream.data.data.data.value.toInt(),
        ));
      }
      await clk.nextPosedge;
      if (received.length == offered.length) {
        break;
      }
    }
    expect(received, offered);
    await Simulator.endSimulation();
  });

  test('terminal recovery holds offers, returns slots and acknowledges VCs',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = IrrevocableReadyValidInterface(
      PoolRequest(
        VirtualChannelLinkBeat(Logic(name: 'flit', width: 10)),
        poolCount: 2,
      ),
    );
    final downstream = ReadyAndValidInterface(
        PoolRequest(Logic(name: 'flit', width: 10), poolCount: 2));
    final requests =
        ReadyAndValidInterface(VirtualChannelAbortRequest(vcCount: 2));
    final completions =
        ReadyAndValidInterface(VirtualChannelCompletion(vcCount: 2));
    final parent = _TerminalParent(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      requests: requests,
      completions: completions,
    );
    final dut = parent.endpoint;
    await parent.build();
    SimCompare.checkIverilogVector(parent, [], buildOnly: true);
    unawaited(Simulator.run());
    Future<void> settle() async {
      final done = Completer<void>();
      Simulator.registerAction(Simulator.time + 1, done.complete);
      await done.future;
    }

    reset.inject(1);
    upstream.valid.inject(0);
    upstream.data.pool.inject(0);
    upstream.data.data.isFence.inject(0);
    upstream.data.data.data.inject(0);
    downstream.ready.inject(0);
    requests.valid.inject(0);
    requests.data.vc.inject(0);
    requests.data.generation.inject(0);
    completions.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    await clk.nextNegedge;
    upstream.valid.inject(1);
    upstream.data.data.data.inject(0x111);
    await settle();
    expect(downstream.valid.value, LogicValue.one);
    expect(upstream.accepted.value, LogicValue.zero);
    await clk.nextPosedge;

    await clk.nextNegedge;
    requests.valid.inject(1);
    await settle();
    expect(requests.accepted.value, LogicValue.one);
    expect(downstream.valid.value, LogicValue.one);
    await clk.nextPosedge;

    await clk.nextNegedge;
    requests.valid.inject(0);
    await settle();
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.data.value.toInt(), 0x111);
    expect(upstream.accepted.value, LogicValue.zero);
    downstream.ready.inject(1);
    completions.ready.inject(1);
    await settle();
    expect(upstream.accepted.value, LogicValue.one);
    expect(parent.output('released').value.toInt(), 1);
    expect(completions.accepted.value, LogicValue.one);
    expect(completions.data.isAbortResolution.value, LogicValue.one);
    expect(completions.data.aborted.value, LogicValue.one);
    await clk.nextPosedge;

    await clk.nextNegedge;
    completions.ready.inject(0);
    upstream.data.pool.inject(1);
    upstream.data.data.data.inject(0x322);
    await settle();
    expect(downstream.accepted.value, LogicValue.one);
    expect(parent.output('released').value.toInt(), 2);
    await clk.nextPosedge;

    await clk.nextNegedge;
    upstream.data.pool.inject(0);
    upstream.data.data.data.inject(0x12);
    await settle();
    expect(upstream.accepted.value, LogicValue.one);
    expect(downstream.valid.value, LogicValue.zero);
    expect(parent.output('released').value.toInt(), 1);
    await clk.nextPosedge;

    await clk.nextNegedge;
    upstream.data.data.isFence.inject(1);
    await settle();
    expect(upstream.accepted.value, LogicValue.one);
    expect(parent.output('released').value.toInt(), 0);
    await clk.nextPosedge;

    var replacementSent = false;
    var abortAcknowledged = false;
    final acknowledgements = <(int, int)>[];
    (int, int)? heldCompletion;
    for (var cycle = 0; cycle < 30; cycle++) {
      await clk.nextNegedge;
      upstream.valid.inject(replacementSent ? 0 : 1);
      upstream.data.data.isFence.inject(0);
      upstream.data.data.data.inject(0x366);
      completions.ready.inject(cycle < 4 ? 0 : 1);
      await settle();
      if (completions.valid.value == LogicValue.one) {
        final value = (
          completions.data.vc.value.toInt(),
          completions.data.aborted.value.toInt(),
        );
        expect(completions.data.isAbortResolution.value, LogicValue.zero);
        if (heldCompletion != null) {
          expect(value, heldCompletion);
        }
        if (completions.ready.value == LogicValue.one) {
          acknowledgements.add(value);
          if (value == (0, 1)) {
            abortAcknowledged = true;
          }
          heldCompletion = null;
        } else {
          heldCompletion = value;
        }
      }
      if (upstream.accepted.value == LogicValue.one) {
        expect(abortAcknowledged, isTrue);
        expect(downstream.accepted.value, LogicValue.one);
        expect(downstream.data.data.value.toInt(), 0x366);
        replacementSent = true;
      }
      await clk.nextPosedge;
      if (replacementSent && acknowledgements.length == 3) {
        break;
      }
    }
    expect(replacementSent, isTrue);
    expect(acknowledgements, containsAll([(0, 1), (1, 0), (0, 0)]));
    expect(acknowledgements.length, 3);
    expect(dut.abortingVcs.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('terminal resolves pre-first, late and same-edge aborts', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = IrrevocableReadyValidInterface(
      PoolRequest(
        VirtualChannelLinkBeat(Logic(name: 'flit', width: 10)),
        poolCount: 3,
      ),
    );
    final downstream = ReadyAndValidInterface(
        PoolRequest(Logic(name: 'flit', width: 10), poolCount: 3));
    final requests =
        ReadyAndValidInterface(VirtualChannelAbortRequest(vcCount: 3));
    final completions =
        ReadyAndValidInterface(VirtualChannelCompletion(vcCount: 3));
    final dut = ReadyValidVirtualChannelRecoveryEndpoint<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      abortRequests: requests,
      completion: completions,
      isFirst: (flit) => flit[8],
      isFinal: (flit) => flit[9],
    );
    await dut.build();
    unawaited(Simulator.run());
    Future<void> step(void Function() drive, void Function() check) async {
      await clk.nextNegedge;
      drive();
      final done = Completer<void>();
      Simulator.registerAction(Simulator.time + 1, done.complete);
      await done.future;
      check();
      await clk.nextPosedge;
    }

    void expectReply(
        {required int generation,
        required bool resolution,
        required bool aborted}) {
      expect(completions.accepted.value, LogicValue.one);
      expect(completions.data.vc.value.toInt(), 2);
      expect(completions.data.generation.value.toInt(), generation);
      expect(completions.data.isAbortResolution.value.toBool(), resolution);
      expect(completions.data.aborted.value.toBool(), aborted);
    }

    reset.inject(1);
    upstream.valid.inject(0);
    upstream.data.pool.inject(2);
    upstream.data.data.isFence.inject(1);
    upstream.data.data.data.inject(0);
    downstream.ready.inject(1);
    requests.valid.inject(0);
    requests.data.vc.inject(3);
    requests.data.generation.inject(0);
    completions.ready.inject(1);
    await clk.nextPosedge;
    reset.inject(0);

    await step(() => requests.valid.inject(1), () {
      expect(dut.invalidAbortVc.value, LogicValue.one);
      expect(requests.ready.value, LogicValue.zero);
    });
    await step(() => requests.data.vc.inject(2), () {
      expect(requests.accepted.value, LogicValue.one);
    });
    await step(() => requests.valid.inject(0), () {
      expectReply(generation: 0, resolution: true, aborted: true);
    });
    await step(() => upstream.valid.inject(1), () {
      expect(upstream.accepted.value, LogicValue.one);
      expect(dut.inputVcReleased.value.toInt(), 0);
    });
    await step(() => upstream.valid.inject(0), () {
      expectReply(generation: 0, resolution: false, aborted: true);
    });

    await step(() {
      upstream.valid.inject(1);
      upstream.data.data.isFence.inject(0);
      upstream.data.data.data.inject(0x355);
    }, () => expect(downstream.accepted.value, LogicValue.one));
    await step(() => upstream.valid.inject(0), () {
      expectReply(generation: 1, resolution: false, aborted: false);
    });
    await step(() {
      requests.data.generation.inject(1);
      requests.valid.inject(1);
    }, () => expect(requests.accepted.value, LogicValue.one));
    await step(() => requests.valid.inject(0), () {
      expectReply(generation: 1, resolution: true, aborted: false);
      expect(dut.abortingVcs.value.toInt(), 0);
    });

    await step(() {
      upstream.valid.inject(1);
      upstream.data.data.data.inject(0x366);
      requests.data.generation.inject(0);
      requests.valid.inject(1);
    }, () {
      expect(requests.accepted.value, LogicValue.one);
      expect(downstream.accepted.value, LogicValue.one);
    });
    await step(() {
      requests.valid.inject(0);
      upstream.valid.inject(0);
    }, () => expectReply(generation: 0, resolution: true, aborted: true));
    await step(() {
      upstream.valid.inject(1);
      upstream.data.data.isFence.inject(1);
    }, () {
      expect(upstream.accepted.value, LogicValue.one);
      expect(dut.inputVcReleased.value.toInt(), 0);
    });
    await step(() => upstream.valid.inject(0), () {
      expectReply(generation: 0, resolution: false, aborted: true);
    });
    await Simulator.endSimulation();
  });

  test('scheduled endpoint core retains a stalled completion', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final valid = Logic();
    final beat = PoolRequest(
      VirtualChannelLinkBeat(Logic(name: 'flit', width: 10)),
      poolCount: 2,
    );
    final takeData = Logic();
    final abortValid = Logic();
    final abort = VirtualChannelAbortRequest(vcCount: 2);
    final takeCompletion = Logic();
    final core = VirtualChannelRecoveryEndpointCore<Logic>(
      clk: clk,
      reset: reset,
      inputValid: valid,
      inputBeat: beat,
      takeData: takeData,
      abortValid: abortValid,
      abortRequest: abort,
      takeCompletion: takeCompletion,
      isFirst: (flit) => flit[8],
      isFinal: (flit) => flit[9],
    );
    await core.build();
    unawaited(Simulator.run());
    final vectors = <Vector>[];
    void record(int clock, {bool check = false}) {
      vectors.add(Vector(
        {
          for (final entry in core.inputs.entries)
            entry.key: entry.key == 'clk' ? clock : entry.value.value,
        },
        check
            ? {
                'inputReady': core.inputReady.value,
                'dataValid': core.dataValid.value,
                'abortReady': core.abortReady.value,
                'completionValid': core.completionValid.value,
                'inputVcReleased': core.inputVcReleased.value,
                if (core.completionValid.value == LogicValue.one)
                  'completion': core.completion.value,
              }
            : {},
      ));
    }

    Future<void> settle() async {
      final done = Completer<void>();
      Simulator.registerAction(Simulator.time + 1, done.complete);
      await done.future;
    }

    reset.inject(1);
    valid.inject(0);
    beat.pool.inject(1);
    beat.data.isFence.inject(0);
    beat.data.data.inject(0x322);
    takeData.inject(1);
    abortValid.inject(0);
    abort.vc.inject(0);
    abort.generation.inject(0);
    takeCompletion.inject(0);
    await settle();
    record(0);
    record(1);
    await clk.nextPosedge;
    reset.inject(0);

    await clk.nextNegedge;
    valid.inject(1);
    await settle();
    expect(core.dataValid.value, LogicValue.one);
    expect(core.inputReady.value, LogicValue.one);
    record(0, check: true);
    record(1);
    await clk.nextPosedge;

    await clk.nextNegedge;
    valid.inject(0);
    abortValid.inject(1);
    await settle();
    expect(core.completionValid.value, LogicValue.one);
    expect(core.completion.vc.value.toInt(), 1);
    expect(core.abortReady.value, LogicValue.one);
    record(0, check: true);
    record(1);
    await clk.nextPosedge;

    await clk.nextNegedge;
    abortValid.inject(0);
    await settle();
    expect(core.completion.vc.value.toInt(), 1);
    expect(core.completion.isAbortResolution.value, LogicValue.zero);
    expect(core.completion.aborted.value, LogicValue.zero);
    record(0, check: true);
    takeCompletion.inject(1);
    await settle();
    record(0, check: true);
    record(1);
    await clk.nextPosedge;

    await clk.nextNegedge;
    await settle();
    expect(core.completionValid.value, LogicValue.one);
    expect(core.completion.vc.value.toInt(), 0);
    expect(core.completion.aborted.value, LogicValue.one);
    expect(core.completion.isAbortResolution.value, LogicValue.one);
    record(0, check: true);
    record(1);
    await clk.nextPosedge;

    await clk.nextNegedge;
    valid.inject(1);
    beat.pool.inject(0);
    beat.data.isFence.inject(1);
    await settle();
    expect(core.inputReady.value, LogicValue.one);
    record(0, check: true);
    record(1);
    await clk.nextPosedge;

    await clk.nextNegedge;
    valid.inject(0);
    await settle();
    expect(core.completionValid.value, LogicValue.one);
    expect(core.completion.vc.value.toInt(), 0);
    expect(core.completion.aborted.value, LogicValue.one);
    expect(core.completion.isAbortResolution.value, LogicValue.zero);
    record(0, check: true);
    record(1);
    await clk.nextPosedge;
    await Simulator.endSimulation();
    SimCompare.checkIverilogVector(core, vectors);
  });

  for (final (shared, pipelined, returnLatency) in [
    for (final shared in [false, true])
      for (final pipelined in [false, true])
        for (final latency in [0, 1, 3]) (shared, pipelined, latency),
  ]) {
    test(
        'two routers return ${shared ? 'shared' : 'private'} slots '
        'with ${pipelined ? 'enabled' : 'disabled'} pipelines '
        'and $returnLatency return cycles', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final flush = Logic();
      final upstream =
          ReadyAndValidInterface(PoolRequest(Logic(width: 10), poolCount: 2));
      final downstream =
          ReadyAndValidInterface(PoolRequest(Logic(width: 10), poolCount: 2));
      final dut = _RouterLink(
        clk: clk,
        reset: reset,
        flush: flush,
        upstream: upstream,
        downstream: downstream,
        shared: shared,
        senderShared: shared,
        pipelined: pipelined,
        returnLatency: returnLatency,
      );
      await dut.build();
      if (pipelined && returnLatency == 3) {
        SimCompare.checkIverilogVector(dut, [], buildOnly: true);
      }
      unawaited(Simulator.run());
      reset.inject(1);
      flush.inject(0);
      upstream.valid.inject(0);
      upstream.data.pool.inject(0);
      upstream.data.data.inject(0);
      downstream.ready.inject(0);
      await clk.nextPosedge;
      reset.inject(0);

      final packet = [
        (0, 0x100 | 0x11),
        (1, 0x300 | 0x21),
        (0, 0x12),
        (0, 0x200 | 0x13),
      ];
      var sent = 0;
      final returned = [0, 0];
      final credited = [0, 0];
      final transmitted = [0, 0];
      var sawCreditStall = false;
      var sawOwnedDuringStall = false;
      var firstSent = false;
      var tailSent = false;
      final releaseHistory = <int>[];
      final received = <int>[];
      int? held;
      for (var cycle = 0; cycle < 100; cycle++) {
        await clk.nextNegedge;
        upstream.valid.inject(sent < packet.length ? 1 : 0);
        if (sent < packet.length) {
          upstream.data.pool.inject(packet[sent].$1);
          upstream.data.data.inject(packet[sent].$2);
        }
        downstream.ready.inject(cycle < 25 ? 0 : 1);
        await Simulator.tick();
        expect(dut.output('invalidStorage').value.toInt(), 0);
        final released = dut.output('released').value.toInt();
        final returnedNow = dut.output('returned').value.toInt();
        releaseHistory.add(released);
        expect(
          returnedNow,
          cycle >= returnLatency ? releaseHistory[cycle - returnLatency] : 0,
        );
        final occupancy = [
          for (var vc = 0; vc < 2; vc++)
            dut.output('occupancy$vc').value.toInt(),
        ];
        final admittedVc = dut.link.accepted.value == LogicValue.one
            ? dut.link.data.pool.value.toInt()
            : null;
        for (var vc = 0; vc < 2; vc++) {
          final available = 1 - transmitted[vc] + credited[vc];
          final inReturnPath = returned[vc] - credited[vc];
          expect(available, inInclusiveRange(0, 1));
          expect(inReturnPath, greaterThanOrEqualTo(0));
          expect(available + occupancy[vc] + inReturnPath, 1);
          if (available == 0 && ((returnedNow >> vc) & 1) != 0) {
            expect(admittedVc, isNot(vc),
                reason: 'The gate uses the opening credit balance.');
          }
          returned[vc] += (released >> vc) & 1;
          credited[vc] += (returnedNow >> vc) & 1;
        }
        final wasFirstSent = firstSent;
        if (admittedVc != null) {
          transmitted[admittedVc]++;
          final flit = dut.link.data.data.value.toInt();
          expect(admittedVc, (flit & 0xff) == 0x21 ? 1 : 0);
          if (flit == 0x111) {
            firstSent = true;
          }
          if (flit == 0x213) {
            tailSent = true;
          }
        }
        if (wasFirstSent && !tailSent) {
          expect(dut.output('allocated').value.toInt() & 1, 1);
        }
        if (dut.output('limited').value == LogicValue.one) {
          sawCreditStall = true;
        }
        if (cycle < 25 && dut.output('allocated').value.toInt() != 0) {
          sawOwnedDuringStall = true;
        }
        if (upstream.accepted.value == LogicValue.one) {
          sent++;
        }
        if (downstream.valid.value == LogicValue.one) {
          final value = downstream.data.data.value.toInt();
          if (held != null) {
            expect(value, held);
          }
          if (downstream.ready.value == LogicValue.one) {
            received.add(value);
            held = null;
          } else {
            held = value;
          }
        }
        await clk.nextPosedge;
        await Simulator.tick();
        for (var vc = 0; vc < 2; vc++) {
          expect(
            dut.output('occupancy$vc').value.toInt(),
            occupancy[vc] + (admittedVc == vc ? 1 : 0) - ((released >> vc) & 1),
          );
        }
        if (received.length == packet.length &&
            credited[0] + credited[1] == packet.length) {
          break;
        }
      }
      expect(sent, packet.length);
      expect(received.where((value) => (value & 0xff) != 0x21),
          [0x111, 0x12, 0x213]);
      expect(received.where((value) => (value & 0xff) == 0x21), [0x321]);
      expect(transmitted, [3, 1]);
      expect(returned, transmitted);
      expect(credited, transmitted);
      expect(sawCreditStall, isTrue);
      expect(sawOwnedDuringStall, isTrue);

      // Reinitialize both routers together after destructive recovery.
      await clk.nextNegedge;
      downstream.ready.inject(0);
      upstream.valid.inject(1);
      upstream.data.pool.inject(0);
      upstream.data.data.inject(0x155);
      for (var cycle = 0; cycle < 30; cycle++) {
        await Simulator.tick();
        if (upstream.accepted.value == LogicValue.one) {
          await clk.nextPosedge;
          upstream.valid.inject(0);
          break;
        }
        await clk.nextPosedge;
        await clk.nextNegedge;
      }
      for (var cycle = 0; cycle < 30; cycle++) {
        await clk.nextNegedge;
        if (downstream.valid.value == LogicValue.one) {
          break;
        }
      }
      expect(downstream.valid.value, LogicValue.one);
      reset.inject(1);
      flush.inject(1);
      await clk.nextPosedge;
      await clk.nextNegedge;
      reset.inject(0);
      flush.inject(0);
      upstream.valid.inject(1);
      upstream.data.data.inject(0x366);
      downstream.ready.inject(1);
      var recoveredSent = false;
      var recovered = false;
      for (var cycle = 0; cycle < 50; cycle++) {
        await Simulator.tick();
        if (upstream.accepted.value == LogicValue.one) {
          recoveredSent = true;
        }
        if (downstream.accepted.value == LogicValue.one) {
          expect(downstream.data.data.value.toInt(), 0x366);
          recovered = true;
        }
        await clk.nextPosedge;
        if (recoveredSent) {
          upstream.valid.inject(0);
        }
        if (recovered) {
          break;
        }
        await clk.nextNegedge;
      }
      expect(recoveredSent, isTrue);
      expect(recovered, isTrue);
      await Simulator.endSimulation();
    });
  }

  for (final (label, config) in [
    (
      'route',
      const VirtualChannelRouterPipelineConfig(routeVcAllocation: true)
    ),
    (
      'switch',
      const VirtualChannelRouterPipelineConfig(switchAllocation: true)
    ),
    ('traversal', const VirtualChannelRouterPipelineConfig(traversal: true)),
    (
      'all',
      const VirtualChannelRouterPipelineConfig(
        routeVcAllocation: true,
        switchAllocation: true,
        traversal: true,
      )
    ),
  ]) {
    for (final shared in [false, true]) {
      test(
          'repeated cancellation cannot revive a blocked $label token '
          'with ${shared ? 'shared' : 'private'} receiver storage', () async {
        final clk = SimpleClockGenerator(10).clk;
        final reset = Logic();
        final flush = Logic();
        final cancel = Logic(width: 2);
        final returnEnable = Logic();
        final upstream =
            ReadyAndValidInterface(PoolRequest(Logic(width: 10), poolCount: 2));
        final downstream =
            ReadyAndValidInterface(PoolRequest(Logic(width: 10), poolCount: 2));
        final dut = _RouterLink(
          clk: clk,
          reset: reset,
          flush: flush,
          cancel: cancel,
          returnEnable: returnEnable,
          upstream: upstream,
          downstream: downstream,
          shared: shared,
          senderShared: shared,
          pipelined: true,
          pipelineConfig: config,
        );
        await dut.build();
        unawaited(Simulator.run());
        reset.inject(1);
        flush.inject(0);
        cancel.inject(0);
        returnEnable.inject(0);
        upstream.valid.inject(0);
        upstream.data.pool.inject(0);
        upstream.data.data.inject(0);
        downstream.ready.inject(1);
        await clk.nextPosedge;
        reset.inject(0);
        final offered = [(0, 0x151), (0, 0x52), (1, 0x363)];
        var sent = 0;
        var blockedSince = -1;
        var cancelPulses = 0;
        var bodyTransferred = false;
        var cancelledTransferred = false;
        var replacementSent = false;
        var replacementTransferred = false;
        var sawPending = false;
        for (var cycle = 0; cycle < 150; cycle++) {
          await clk.nextNegedge;
          final sendReplacement = blockedSince >= 0 &&
              cycle - blockedSince >= 8 &&
              !replacementSent;
          upstream.valid
              .inject(sent < offered.length || sendReplacement ? 1 : 0);
          if (sent < offered.length) {
            upstream.data.pool.inject(offered[sent].$1);
            upstream.data.data.inject(offered[sent].$2);
          } else if (sendReplacement) {
            upstream.data.pool.inject(1);
            upstream.data.data.inject(0x364);
          }
          if (blockedSince < 0 &&
              sent == offered.length &&
              dut.output('allocated').value.toInt() == 3 &&
              dut.output('senderOccupancy1').value.toInt() == 0 &&
              dut.output('returnPending').value.toInt() == 1) {
            blockedSince = cycle;
          }
          final elapsed = blockedSince < 0 ? -1 : cycle - blockedSince;
          final pulse = elapsed >= 6 && elapsed < 26 && elapsed.isEven;
          cancel.inject(pulse ? 2 : 0);
          if (pulse) {
            cancelPulses++;
          }
          returnEnable.inject(elapsed >= 28 ? 1 : 0);
          await Simulator.tick();
          expect(dut.output('returnOverflow').value.toInt(), 0);
          if (elapsed >= 8 && elapsed < 28) {
            expect(dut.output('cancelPending').value.toInt() & 2, 2);
            sawPending = true;
          }
          if (upstream.accepted.value == LogicValue.one) {
            if (sent < offered.length) {
              sent++;
            } else {
              replacementSent = true;
            }
          }
          if (dut.link.accepted.value == LogicValue.one) {
            final flit = dut.link.data.data.value.toInt();
            if (flit == 0x52) {
              bodyTransferred = true;
            }
            if (flit == 0x363) {
              cancelledTransferred = true;
            }
            if (flit == 0x364) {
              replacementTransferred = true;
            }
          }
          await clk.nextPosedge;
          if (bodyTransferred && replacementTransferred) {
            break;
          }
        }
        expect(blockedSince, greaterThanOrEqualTo(0));
        expect(cancelPulses, 10);
        expect(sawPending, isTrue);
        expect(bodyTransferred, isTrue);
        expect(replacementSent, isTrue);
        expect(replacementTransferred, isTrue);
        expect(dut.output('cancelPending').value.toInt() & 2, 0);
        expect(cancelledTransferred, isFalse,
            reason: 'A cancelled token must not become live after epoch wrap.');
        await Simulator.endSimulation();
      });
    }
  }

  for (final shared in [false, true]) {
    test(
        'cancellation drains multiple in-flight tokens '
        'with ${shared ? 'shared' : 'private'} sender storage', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final flush = Logic();
      final cancel = Logic(width: 2);
      final returnEnable = Logic();
      final upstream =
          ReadyAndValidInterface(PoolRequest(Logic(width: 10), poolCount: 2));
      final downstream =
          ReadyAndValidInterface(PoolRequest(Logic(width: 10), poolCount: 2));
      final dut = _RouterLink(
        clk: clk,
        reset: reset,
        flush: flush,
        cancel: cancel,
        returnEnable: returnEnable,
        upstream: upstream,
        downstream: downstream,
        shared: shared,
        senderShared: shared,
        pipelined: true,
      );
      await dut.build();
      unawaited(Simulator.run());
      final vectors = <Vector>[];
      void recordVector({required int clock, bool checkOutputs = false}) {
        vectors.add(Vector(
          {
            for (final entry in dut.inputs.entries)
              entry.key: entry.key == 'clk' ? clock : entry.value.value,
          },
          checkOutputs
              ? {
                  'cancelPending': dut.output('cancelPending').value,
                  'linkAccepted': dut.output('linkAccepted').value,
                  if (dut.output('linkAccepted').value == LogicValue.one)
                    'linkData': dut.output('linkData').value,
                }
              : {},
        ));
      }

      reset.inject(1);
      flush.inject(0);
      cancel.inject(0);
      returnEnable.inject(0);
      upstream.valid.inject(0);
      upstream.data.pool.inject(0);
      upstream.data.data.inject(0);
      downstream.ready.inject(1);
      await Simulator.tick();
      recordVector(clock: 0);
      recordVector(clock: 1);
      await clk.nextPosedge;
      reset.inject(0);

      final offered = [0x111, 0x12, 0x13, 0x14, 0x215];
      var sent = 0;
      var cancelCycle = -1;
      var replacementSent = false;
      var replacementTransferred = false;
      var sawPending = false;
      final transmitted = <int>[];
      for (var cycle = 0; cycle < 100; cycle++) {
        await clk.nextNegedge;
        final replacement = cancelCycle >= 0 && !replacementSent;
        upstream.valid.inject(sent < offered.length || replacement ? 1 : 0);
        upstream.data.pool.inject(0);
        if (sent < offered.length) {
          upstream.data.data.inject(offered[sent]);
        } else if (replacement) {
          upstream.data.data.inject(0x366);
        }
        if (cancelCycle < 0 &&
            sent == offered.length &&
            dut.output('senderOccupancy0').value.toInt() == 0 &&
            dut.output('returnPending').value.toInt() == 1) {
          cancelCycle = cycle;
        }
        cancel.inject(cycle == cancelCycle ? 1 : 0);
        returnEnable
            .inject(cancelCycle >= 0 && cycle - cancelCycle >= 15 ? 1 : 0);
        await Simulator.tick();
        recordVector(clock: 0, checkOutputs: true);
        recordVector(clock: 1);
        if (dut.output('cancelPending').value.toInt() & 1 != 0) {
          sawPending = true;
        }
        if (upstream.accepted.value == LogicValue.one) {
          if (sent < offered.length) {
            sent++;
          } else {
            replacementSent = true;
          }
        }
        if (dut.link.accepted.value == LogicValue.one) {
          final flit = dut.link.data.data.value.toInt();
          transmitted.add(flit);
          if (flit == 0x366) {
            replacementTransferred = true;
          }
        }
        await clk.nextPosedge;
        if (replacementTransferred) {
          break;
        }
      }
      expect(cancelCycle, greaterThanOrEqualTo(0));
      expect(sawPending, isTrue);
      expect(replacementSent, isTrue);
      expect(replacementTransferred, isTrue);
      expect(transmitted, [0x111, 0x366]);
      expect(dut.output('cancelPending').value.toInt() & 1, 0);
      await Simulator.endSimulation();
      if (!shared) {
        SimCompare.checkIverilogVector(dut, vectors);
      }
    });
  }

  for (final resetPending in [false, true]) {
    test(
        'cancel and transfer on separate outputs'
        '${resetPending ? ' with reset during drain' : ''}', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final cancel = Logic(width: 2);
      final upstreams = List.generate(
        2,
        (_) => ReadyAndValidInterface(
          PoolRequest(Logic(width: 10), poolCount: 1),
        ),
      );
      final downstreams = List.generate(
        2,
        (_) => ReadyAndValidInterface(
          PoolRequest(Logic(width: 10), poolCount: 1),
        ),
      );
      final router = ReadyValidVirtualChannelRouter<Logic>(
        clk: clk,
        reset: reset,
        upstreams: upstreams,
        downstreams: downstreams,
        creditReturnCounts: [Const(0), Const(0)],
        inputVcCount: 1,
        outputVcCount: 1,
        inputVcDepth: 2,
        maximumOutputVcCredits: const [2, 2],
        initialOutputVcCredits: const [2, 2],
        routeCandidateGenerator: (flit) =>
            mux(flit[7], Const(2, width: 2), Const(1, width: 2)),
        isFirst: (flit) => flit[8],
        isFinal: (flit) => flit[9],
        pipelineConfig: const VirtualChannelRouterPipelineConfig(
          routeVcAllocation: true,
          switchAllocation: true,
          traversal: true,
        ),
        cancelInputVcs: cancel,
      );
      await router.build();
      unawaited(Simulator.run());
      reset.inject(1);
      cancel.inject(0);
      for (var input = 0; input < 2; input++) {
        upstreams[input].valid.inject(0);
        upstreams[input].data.pool.inject(0);
        upstreams[input].data.data.inject(0);
        downstreams[input].ready.inject(0);
      }
      await clk.nextPosedge;
      reset.inject(0);
      final sent = [false, false];
      var outputsBlocked = false;
      for (var cycle = 0; cycle < 50; cycle++) {
        await clk.nextNegedge;
        for (var input = 0; input < 2; input++) {
          upstreams[input].valid.inject(sent[input] ? 0 : 1);
          upstreams[input].data.data.inject(input == 0 ? 0x311 : 0x3a2);
        }
        await Simulator.tick();
        for (var input = 0; input < 2; input++) {
          if (upstreams[input].accepted.value == LogicValue.one) {
            sent[input] = true;
          }
        }
        if (downstreams
            .every((output) => output.valid.value == LogicValue.one)) {
          outputsBlocked = true;
          break;
        }
        await clk.nextPosedge;
      }
      expect(sent, [true, true]);
      expect(outputsBlocked, isTrue);
      cancel.inject(1);
      downstreams[1].ready.inject(1);
      await Simulator.tick();
      expect(downstreams[0].valid.value, LogicValue.zero);
      expect(downstreams[1].accepted.value, LogicValue.one);
      expect(downstreams[1].data.data.value.toInt(), 0x3a2);
      await clk.nextPosedge;
      await Simulator.tick();
      expect(router.cancelPendingInputVcs.value.toInt() & 1, 1);
      await clk.nextNegedge;
      cancel.inject(0);
      downstreams[0].ready.inject(1);
      if (resetPending) {
        reset.inject(1);
        await clk.nextPosedge;
        await clk.nextNegedge;
        reset.inject(0);
      }
      upstreams[0].valid.inject(1);
      upstreams[0].data.data.inject(0x322);
      var replacementSent = false;
      var replacementTransferred = false;
      for (var cycle = 0; cycle < 50; cycle++) {
        await Simulator.tick();
        if (upstreams[0].accepted.value == LogicValue.one) {
          replacementSent = true;
        }
        if (downstreams[0].accepted.value == LogicValue.one) {
          expect(downstreams[0].data.data.value.toInt(), 0x322);
          replacementTransferred = true;
        }
        await clk.nextPosedge;
        if (replacementSent) {
          upstreams[0].valid.inject(0);
        }
        if (replacementTransferred) {
          break;
        }
        await clk.nextNegedge;
      }
      expect(replacementSent, isTrue);
      expect(replacementTransferred, isTrue);
      expect(router.cancelPendingInputVcs.value.toInt() & 1, 0);
      await Simulator.endSimulation();
    });
  }

  for (final shared in [false, true]) {
    test(
        'stalled returns from both VCs can be delivered together '
        'with ${shared ? 'shared' : 'private'} receiver storage', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final flush = Logic();
      final returnEnable = Logic();
      final upstream =
          ReadyAndValidInterface(PoolRequest(Logic(width: 10), poolCount: 2));
      final downstream =
          ReadyAndValidInterface(PoolRequest(Logic(width: 10), poolCount: 2));
      final dut = _RouterLink(
        clk: clk,
        reset: reset,
        flush: flush,
        returnEnable: returnEnable,
        upstream: upstream,
        downstream: downstream,
        shared: shared,
        pipelined: true,
      );
      await dut.build();
      if (shared) {
        SimCompare.checkIverilogVector(dut, [], buildOnly: true);
      }
      unawaited(Simulator.run());
      reset.inject(1);
      flush.inject(0);
      returnEnable.inject(0);
      upstream.valid.inject(0);
      upstream.data.pool.inject(0);
      upstream.data.data.inject(0);
      downstream.ready.inject(1);
      await clk.nextPosedge;
      reset.inject(0);

      final offered = [(0, 0x111), (1, 0x121), (0, 0x211), (1, 0x221)];
      final received = <int>[];
      var sent = 0;
      var simultaneousReturn = false;
      for (var cycle = 0; cycle < 100; cycle++) {
        await clk.nextNegedge;
        upstream.valid.inject(sent < offered.length ? 1 : 0);
        if (sent < offered.length) {
          upstream.data.pool.inject(offered[sent].$1);
          upstream.data.data.inject(offered[sent].$2);
        }
        final readyToReturn = !simultaneousReturn &&
            dut.output('returnPending').value.toInt() == 3;
        returnEnable.inject(readyToReturn ? 1 : 0);
        await Simulator.tick();
        expect(dut.output('returnOverflow').value.toInt(), 0);
        if (readyToReturn) {
          expect(dut.output('returned').value.toInt(), 3);
          expect(dut.link.accepted.value, LogicValue.zero,
              reason: 'Returns cannot fund sends on this edge.');
          simultaneousReturn = true;
        }
        if (upstream.accepted.value == LogicValue.one) {
          sent++;
        }
        if (downstream.accepted.value == LogicValue.one) {
          received.add(downstream.data.data.value.toInt());
        }
        await clk.nextPosedge;
        if (received.length == offered.length) {
          break;
        }
      }
      expect(simultaneousReturn, isTrue);
      expect(sent, offered.length);
      expect(received.length, offered.length, reason: 'Received $received');
      expect(received.where((value) => (value & 0xff) == 0x11), [0x111, 0x211]);
      expect(received.where((value) => (value & 0xff) == 0x21), [0x121, 0x221]);

      for (var cycle = 0;
          cycle < 30 && dut.output('returnPending').value.toInt() != 3;
          cycle++) {
        await clk.nextNegedge;
      }
      expect(dut.output('returnPending').value.toInt(), 3);
      reset.inject(1);
      flush.inject(1);
      await clk.nextPosedge;
      await clk.nextNegedge;
      reset.inject(0);
      flush.inject(0);
      returnEnable.inject(1);
      await Simulator.tick();
      expect(dut.output('returnPending').value.toInt(), 0);
      expect(dut.output('returned').value.toInt(), 0);
      await Simulator.endSimulation();
    });

    test(
        'cancel retains a partial packet while the other VC progresses '
        'with ${shared ? 'shared' : 'private'} receiver storage', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final flush = Logic();
      final cancel = Logic(width: 2);
      final upstream =
          ReadyAndValidInterface(PoolRequest(Logic(width: 10), poolCount: 2));
      final downstream =
          ReadyAndValidInterface(PoolRequest(Logic(width: 10), poolCount: 2));
      final dut = _RouterLink(
        clk: clk,
        reset: reset,
        flush: flush,
        cancel: cancel,
        upstream: upstream,
        downstream: downstream,
        shared: shared,
        pipelined: false,
        returnLatency: 80,
      );
      await dut.build();
      unawaited(Simulator.run());
      reset.inject(1);
      flush.inject(0);
      cancel.inject(0);
      upstream.valid.inject(0);
      upstream.data.pool.inject(0);
      upstream.data.data.inject(0);
      downstream.ready.inject(1);
      await clk.nextPosedge;
      reset.inject(0);

      final offered = [
        (0, 0x111),
        (1, 0x121),
        (0, 0x12),
        (1, 0x221),
        (0, 0x366),
      ];
      final received = <int>[];
      var sent = 0;
      var cancelled = false;
      var senderBodyRetained = false;
      var sawDelayedReturn = false;
      for (var cycle = 0; cycle < 250; cycle++) {
        await clk.nextNegedge;
        final offerValid = sent < 4 || (cancelled && sent < offered.length);
        upstream.valid.inject(offerValid ? 1 : 0);
        if (offerValid) {
          upstream.data.pool.inject(offered[sent].$1);
          upstream.data.data.inject(offered[sent].$2);
        }
        final cancelNow = !cancelled &&
            sent == 4 &&
            received.contains(0x111) &&
            received.contains(0x121);
        cancel.inject(cancelNow ? 1 : 0);
        await Simulator.tick();
        if (upstream.accepted.value == LogicValue.one) {
          sent++;
        }
        if (downstream.accepted.value == LogicValue.one) {
          received.add(downstream.data.data.value.toInt());
        }
        if (cancelled && dut.output('returned').value.toInt() & 1 != 0) {
          sawDelayedReturn = true;
        }
        if (cancelNow) {
          expect(dut.output('senderOccupancy0').value.toInt(), 1);
          senderBodyRetained = true;
          cancelled = true;
        }
        expect(dut.output('invalidStorage').value.toInt(), 0);
        await clk.nextPosedge;
        if (sent == offered.length &&
            received.contains(0x221) &&
            sawDelayedReturn) {
          break;
        }
      }
      await clk.nextNegedge;
      await Simulator.tick();
      expect(cancelled, isTrue);
      expect(senderBodyRetained, isTrue);
      expect(sawDelayedReturn, isTrue);
      expect(sent, offered.length);
      expect(received, [0x111, 0x121, 0x221]);
      expect(dut.output('senderOccupancy0').value.toInt(), 2);
      expect(dut.output('allocated').value.toInt() & 1, 0);
      expect(dut.output('receiverAllocated').value.toInt() & 1, 1);
      await Simulator.endSimulation();
    });
  }
}
