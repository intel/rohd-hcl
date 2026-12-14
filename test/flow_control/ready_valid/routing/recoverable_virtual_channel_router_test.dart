// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// recoverable_virtual_channel_router_test.dart
// Exercises hop-by-hop packet recovery and slot accounting.
//
// 2026 December 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart' show Vector;
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

typedef _Flit = Frame<Logic>;
typedef _Reply = ({int vc, int generation, bool resolution, bool aborted});
typedef _Beat = ({int vc, int word, bool fence});

_Flit _flit() => Frame(Logic(name: 'word', width: 9));

VirtualChannelRecoveryLink<_Flit> _link() => (
      forward: IrrevocableReadyValidInterface(
          PoolRequest(VirtualChannelLinkBeat(_flit()), poolCount: 2)),
      abortRequests: IrrevocableReadyValidInterface(
          VirtualChannelAbortRequest(vcCount: 2)),
      completions:
          IrrevocableReadyValidInterface(VirtualChannelCompletion(vcCount: 2)),
    );

class _Network extends Module {
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final enableTerminalAbort = Logic();
  final enableTerminalReply = Logic();
  final enableTerminalFence = Logic();
  final enableFirstCredit = Logic();
  final enableSecondCredit = Logic();
  final cleanupDone = Logic(width: 2);
  final source = _link();
  final sink = ReadyAndValidInterface(PoolRequest(_flit(), poolCount: 2));
  final tx = List.generate(3, (_) => _link());
  final rx = List.generate(3, (_) => _link());
  final returns = [
    for (var hop = 0; hop < 3; hop++)
      LogicArray([2], 2, name: 'creditCounts$hop'),
  ];
  final released = <Logic>[];
  final returnOverflow = <Logic>[];
  late final List<ReadyValidRecoverableVirtualChannelRouter<_Flit>> routers;
  late final ReadyValidVirtualChannelRecoveryEndpoint<_Flit> endpoint;

  _Network({
    required bool shared,
    required bool pipelined,
    bool routeViaSecondOutput = false,
  }) : super(name: 'recovery_network') {
    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);
    final lastAbortEnable =
        addInput('enableTerminalAbort', enableTerminalAbort);
    final lastReplyEnable =
        addInput('enableTerminalReply', enableTerminalReply);
    final lastFenceEnable =
        addInput('enableTerminalFence', enableTerminalFence);
    final firstCreditEnable = addInput('enableFirstCredit', enableFirstCredit);
    final secondCreditEnable =
        addInput('enableSecondCredit', enableSecondCredit);
    final cleaned = addInput('cleanupDone', cleanupDone, width: 2);
    final input = (
      forward: addPairInterface(source.forward, PairRole.consumer,
          uniquify: (port) => 'source_forward_$port'),
      abortRequests: addPairInterface(source.abortRequests, PairRole.consumer,
          uniquify: (port) => 'source_abort_$port'),
      completions: addPairInterface(source.completions, PairRole.provider,
          uniquify: (port) => 'source_completion_$port'),
    );
    final output = addPairInterface(sink, PairRole.provider,
        uniquify: (port) => 'terminal_$port');
    final pipeline = VirtualChannelRouterPipelineConfig(
      routeVcAllocation: pipelined,
      switchAllocation: pipelined,
      traversal: pipelined,
    );
    final otherOutput = _link();
    final otherCredits = LogicArray([2], 2, name: 'otherCredits');
    bool useAlternate(int hop) => hop == 1 && routeViaSecondOutput;
    if (routeViaSecondOutput) {
      otherOutput.forward.ready <= Const(0);
      otherOutput.abortRequests.ready <= Const(0);
      otherOutput.completions.valid <= Const(0);
      otherOutput.completions.data <=
          Const(0, width: otherOutput.completions.data.width);
      otherCredits <= Const(0, width: otherCredits.width);
    }
    routers = [
      for (var hop = 0; hop < 3; hop++)
        ReadyValidRecoverableVirtualChannelRouter<_Flit>(
          clk: clock,
          reset: rst,
          upstreams: [if (hop == 0) input else rx[hop - 1]],
          downstreams: [if (useAlternate(hop)) otherOutput, tx[hop]],
          creditReturnCounts: [
            if (useAlternate(hop)) otherCredits,
            returns[hop]
          ],
          inputVcDepth: shared ? 8 : 4,
          maximumOutputVcCredits: [
            if (useAlternate(hop)) ...[1, 1],
            1,
            1
          ],
          initialOutputVcCredits: [
            if (useAlternate(hop)) ...[0, 0],
            1,
            1
          ],
          routeCandidateGenerator: (_) =>
              useAlternate(hop) ? Const(2, width: 2) : Const(1),
          isFirst: (flit) => flit.data[8],
          isFinal: (flit) => flit.last,
          inputBufferOrganization: shared
              ? VirtualChannelInputBufferOrganization.sharedCachedHeads
              : VirtualChannelInputBufferOrganization.privateQueues,
          pipelineConfig: pipeline,
          name: 'router$hop',
        ),
    ];
    endpoint = ReadyValidVirtualChannelRecoveryEndpoint<_Flit>(
      clk: clock,
      reset: rst,
      upstream: rx.last.forward,
      downstream: output,
      abortRequests: rx.last.abortRequests,
      completion: rx.last.completions,
      isFirst: (flit) => flit.data[8],
      isFinal: (flit) => flit.last,
      abortCleanupDone: cleaned,
    );

    void connect<T extends Logic>(ReadyValidInterface<T> sender,
        ReadyValidInterface<T> receiver, Logic enable) {
      receiver.valid <= sender.valid & enable;
      receiver.data <= sender.data;
      sender.ready <= receiver.ready & enable;
    }

    for (var hop = 0; hop < 3; hop++) {
      final last = hop == 2;
      connect(
          tx[hop].forward,
          rx[hop].forward,
          last
              ? lastFenceEnable | ~tx[hop].forward.data.data.isFence
              : Const(1));
      final queuedAbort =
          IrrevocableReadyValidInterface(tx[hop].abortRequests.data.clone());
      ReadyValidRegisterSlice<VirtualChannelAbortRequest>(
        clk: clock,
        reset: rst,
        upstream: tx[hop].abortRequests,
        downstream: queuedAbort,
        name: 'abortLink$hop',
      );
      connect(queuedAbort, rx[hop].abortRequests,
          last ? lastAbortEnable : Const(1));
      final queuedReply =
          IrrevocableReadyValidInterface(rx[hop].completions.data.clone());
      ReadyValidRegisterSlice<VirtualChannelCompletion>(
        clk: clock,
        reset: rst,
        upstream: rx[hop].completions,
        downstream: queuedReply,
        name: 'replyLink$hop',
      );
      connect(
          queuedReply, tx[hop].completions, last ? lastReplyEnable : Const(1));

      final pop =
          last ? endpoint.inputVcReleased : routers[hop + 1].inputVcDequeued;
      released.add(pop);
      final pending = ValidOnlyInterface(Logic(width: 2, name: 'slots'));
      final delayed = ValidOnlyInterface(pending.data.clone());
      pending.valid <= Const(1);
      pending.data <= pop;
      ValidOnlyDelay<Logic>(
        clk: clock,
        reset: rst,
        upstream: pending,
        downstream: delayed,
        latency: 3,
        name: 'creditDelay$hop',
      );
      for (var vc = 0; vc < 2; vc++) {
        final ready = switch ((hop, vc)) {
          (0, 0) => firstCreditEnable,
          (1, 0) => secondCreditEnable,
          _ => Const(1),
        };
        final accumulator = CreditReturnCoalescer(
          clk: clock,
          reset: rst,
          creditReturned: delayed.valid & delayed.data[vc],
          maximumPending: 1,
          maximumBatch: 1,
          releaseReady: ready,
          name: 'coalescer${hop}_$vc',
        );
        returns[hop].elements[vc] <=
            (accumulator.releaseValid & ready).zeroExtend(2);
        returnOverflow.add(accumulator.overflow);
      }

      final allocated = routers[hop].allocatedOutputVcs;
      addOutput('allocated$hop', width: allocated.width) <= allocated;
      addOutput('released$hop', width: 2) <= pop;
      addOutput('linkAccept$hop') <= tx[hop].forward.accepted;
      addOutput('linkBeat$hop', width: tx[hop].forward.data.width) <=
          tx[hop].forward.data;
    }
    addOutput('cleanupPending', width: 2) <= endpoint.cleanupPendingVcs;
    addOutput('sourceReplyValid') <= input.completions.valid;
    addOutput('sourceReply', width: input.completions.data.width) <=
        input.completions.data;
  }
}

bool _high(Logic signal) => signal.value == LogicValue.one;

_Reply _reply(VirtualChannelCompletion data) => (
      vc: data.vc.value.toInt(),
      generation: data.generation.value.toInt(),
      resolution: _high(data.isAbortResolution),
      aborted: _high(data.aborted),
    );

int _word(_Flit flit) =>
    flit.data.value.toInt() | (flit.last.value.toInt() << 9);

class _Run {
  final _Network dut;
  final bool replay;
  final vectors = <Vector>[];
  final terminalWords = <(int, int)>[];
  final sourceReplies = <_Reply>[];
  final terminalReplies = <_Reply>[];
  final deliveredTerminalReplies = <_Reply>[];
  final forwarded = [for (var hop = 0; hop < 3; hop++) <_Beat>[]];
  final acceptedAborts = [for (var hop = 0; hop < 3; hop++) <(int, int)>[]];
  final transferred = List.generate(3, (_) => [0, 0]);
  final freed = List.generate(3, (_) => [0, 0]);
  final credited = List.generate(3, (_) => [0, 0]);
  final rootAccepted = [0, 0];
  final rootReleased = [0, 0];
  final stalled = <Logic, LogicValue>{};
  int sourceSends = 0;
  int sourceRequests = 0;

  _Run(this.dut, {this.replay = false});

  void _offer(int vc, int flit, {required bool fence}) {
    final port = dut.source.forward;
    port.valid.inject(1);
    port.data.pool.inject(vc);
    port.data.data.isFence.inject(fence ? 1 : 0);
    port.data.data.data.data.inject(flit & 0x1ff);
    port.data.data.data.last.inject(flit >> 9);
  }

  Future<void> start() async {
    await dut.build();
    unawaited(Simulator.run());
    dut.reset.inject(1);
    dut.enableTerminalAbort.inject(1);
    dut.enableTerminalReply.inject(1);
    dut.enableTerminalFence.inject(1);
    dut.enableFirstCredit.inject(1);
    dut.enableSecondCredit.inject(1);
    dut.cleanupDone.inject(0);
    _offer(0, 0, fence: false);
    dut.source.forward.valid.inject(0);
    dut.source.abortRequests.valid.inject(0);
    dut.source.abortRequests.data.vc.inject(0);
    dut.source.abortRequests.data.generation.inject(0);
    dut.source.completions.ready.inject(1);
    dut.sink.ready.inject(1);
    await _settle();
    _record();
    await dut.clk.nextPosedge;
  }

  void resetAccounting() {
    stalled.clear();
    for (final counts in [
      rootAccepted,
      rootReleased,
      ...transferred,
      ...freed,
      ...credited
    ]) {
      counts.fillRange(0, 2, 0);
    }
  }

  Future<void> _settle() {
    final done = Completer<void>();
    Simulator.registerAction(Simulator.time + 1, done.complete);
    return done.future;
  }

  void _record({bool check = false}) {
    if (!replay) {
      return;
    }
    final inputs = {
      for (final entry in dut.inputs.entries) entry.key: entry.value.value,
    };
    vectors.add(Vector({
      ...inputs,
      'clk': 0
    }, {
      if (check) ...{
        for (var hop = 0; hop < 3; hop++) ...{
          'allocated$hop': dut.output('allocated$hop').value,
          'released$hop': dut.output('released$hop').value,
          'linkAccept$hop': dut.output('linkAccept$hop').value,
          if (_high(dut.tx[hop].forward.accepted))
            'linkBeat$hop': dut.output('linkBeat$hop').value,
        },
        'cleanupPending': dut.endpoint.cleanupPendingVcs.value,
        'sourceReplyValid': dut.source.completions.valid.value,
        if (_high(dut.source.completions.valid))
          'sourceReply': dut.source.completions.data.value,
      },
    }));
    vectors.add(Vector({...inputs, 'clk': 1}, {}));
  }

  void _checkStable(ReadyValidInterface<Logic> port) {
    if (stalled.remove(port.valid) case final held?) {
      expect(port.valid.value, LogicValue.one);
      expect(port.data.value, held);
    }
    if (_high(port.valid) && !_high(port.ready)) {
      stalled[port.valid] = port.data.value;
    }
  }

  Future<void> tick([void Function()? drive]) async {
    await dut.clk.nextNegedge;
    drive?.call();
    await _settle();
    if (!_high(dut.reset)) {
      _observe();
    }
    _record(check: !_high(dut.reset));
    await dut.clk.nextPosedge;
  }

  void _observe() {
    for (final router in dut.routers) {
      for (final diagnosis in [
        router.invalidInputLinks,
        router.invalidReplies,
        router.invalidInputStorageCommit,
        router.invalidDatapathCommit,
        router.noRouteCandidate,
      ]) {
        expect(diagnosis.value.toInt(), 0, reason: diagnosis.name);
      }
    }
    for (final diagnosis in [
      dut.endpoint.invalidInputVc,
      dut.endpoint.invalidAbortVc,
      dut.endpoint.invalidFraming,
      ...dut.returnOverflow,
    ]) {
      expect(diagnosis.value, LogicValue.zero, reason: diagnosis.name);
    }
    _checkStable(dut.sink);
    _checkStable(dut.source.completions);
    for (var vc = 0; vc < 2; vc++) {
      expect(dut.routers.first.inputVcOccupancies[vc].value.toInt(),
          rootAccepted[vc] - rootReleased[vc]);
      rootReleased[vc] += dut.routers.first.inputVcDequeued[vc].value.toInt();
    }
    if (_high(dut.source.forward.accepted)) {
      sourceSends++;
      if (!_high(dut.source.forward.data.data.isFence)) {
        rootAccepted[dut.source.forward.data.pool.value.toInt()]++;
      }
    }
    if (_high(dut.source.abortRequests.accepted)) {
      sourceRequests++;
    }
    if (_high(dut.source.completions.accepted)) {
      sourceReplies.add(_reply(dut.source.completions.data));
    }
    if (_high(dut.sink.accepted)) {
      terminalWords
          .add((dut.sink.data.pool.value.toInt(), _word(dut.sink.data.data)));
    }
    if (_high(dut.rx.last.completions.accepted)) {
      terminalReplies.add(_reply(dut.rx.last.completions.data));
    }
    if (_high(dut.tx.last.completions.accepted)) {
      deliveredTerminalReplies.add(_reply(dut.tx.last.completions.data));
    }
    for (var hop = 0; hop < 3; hop++) {
      final link = dut.tx[hop];
      _checkStable(link.forward);
      _checkStable(link.abortRequests);
      _checkStable(dut.rx[hop].completions);
      if (_high(link.abortRequests.accepted)) {
        acceptedAborts[hop].add((
          link.abortRequests.data.vc.value.toInt(),
          link.abortRequests.data.generation.value.toInt(),
        ));
      }
      final forward = link.forward;
      final taken = _high(forward.accepted);
      final fence = taken && _high(forward.data.data.isFence);
      final vc = taken ? forward.data.pool.value.toInt() : null;
      if (vc != null) {
        forwarded[hop]
            .add((vc: vc, word: _word(forward.data.data.data), fence: fence));
      }
      for (var pool = 0; pool < 2; pool++) {
        final occupied = hop == 2
            ? 0
            : dut.routers[hop + 1].inputVcOccupancies[pool].value.toInt();
        final credit = 1 - transferred[hop][pool] + credited[hop][pool];
        final returning = freed[hop][pool] - credited[hop][pool];
        expect(occupied, transferred[hop][pool] - freed[hop][pool]);
        expect(credit, inInclusiveRange(0, 1));
        expect(returning, inInclusiveRange(0, 1));
        expect(credit + occupied + returning, 1);
        if (vc == pool && !fence) {
          expect(credit, 1, reason: 'Debit must use the opening balance.');
          transferred[hop][pool]++;
        }
        freed[hop][pool] += dut.released[hop][pool].value.toInt();
        credited[hop][pool] += dut.returns[hop].elements[pool].value.toInt();
      }
    }
  }

  Future<void> until(bool Function() condition, String reason) async {
    for (var cycle = 0; cycle < 120 && !condition(); cycle++) {
      await tick();
    }
    expect(condition(), isTrue, reason: reason);
  }

  Future<void> flit(int vc, int word, {bool fence = false}) async {
    final count = sourceSends;
    await tick(() => _offer(vc, word, fence: fence));
    await until(() => sourceSends > count, 'Source beat $word on VC $vc');
    await tick(() => dut.source.forward.valid.inject(0));
  }

  Future<void> abort(int vc, int generation) async {
    final count = sourceRequests;
    await tick(() {
      dut.source.abortRequests.valid.inject(1);
      dut.source.abortRequests.data.vc.inject(vc);
      dut.source.abortRequests.data.generation.inject(generation);
    });
    await until(() => sourceRequests > count, 'Abort request on VC $vc');
    await tick(() => dut.source.abortRequests.valid.inject(0));
  }
}

void main() {
  tearDown(Simulator.reset);

  for (final pipelined in [false, true]) {
    for (final shared in [false, true]) {
      test(
          'three hops recover a ${shared ? 'missing' : 'queued'} tail with '
          '${shared ? 'shared' : 'private'} storage and '
          '${pipelined ? 'all' : 'no'} optional slices', () async {
        final dut = _Network(
          shared: shared,
          pipelined: pipelined,
          routeViaSecondOutput: shared && pipelined,
        );
        final run = _Run(dut, replay: shared && pipelined);
        await run.start();
        try {
          await run.tick(() {
            dut.reset.inject(0);
            dut.enableSecondCredit.inject(0);
            dut.enableTerminalFence.inject(0);
            dut.sink.ready.inject(0);
          });
          await run.flit(1, 0x111);
          final pipelineCapacity = pipelined ? 6 : 2;
          final oldBodies = 2 * pipelineCapacity + 4;
          for (var word = 1; word <= oldBodies; word++) {
            final tail = !shared && word == oldBodies ? 0x200 : 0;
            await run.flit(1, tail | word);
          }
          await run.until(() => _high(dut.sink.valid), 'Held terminal header');
          await run.until(
              () =>
                  run.transferred.first[0] == pipelineCapacity + 2 &&
                  dut.routers[1].inputVcOccupancies[0].value.toInt() == 1,
              'A credited old body is retained at the middle router');
          expect(dut.routers.first.inputVcOccupancies[1].value.toInt(),
              greaterThan(0));
          final flitsBeforeAbort = run.transferred.first[0];
          await run.tick(() => dut.enableFirstCredit.inject(0));

          await run.abort(1, 0);
          expect(
              run.sourceReplies,
              contains(
                  (vc: 1, generation: 0, resolution: true, aborted: true)));
          if (shared) {
            expect(dut.routers.first.inputVcOccupancies[1].value.toInt(),
                greaterThan(0),
                reason: 'Fence arrives during the local drain.');
            await run.flit(1, 0, fence: true);
          }
          await run.flit(0, 0x322);
          await run.until(() => _high(dut.endpoint.abortingVcs[0]),
              'Abort reached terminal');
          expect(run.acceptedAborts, [
            [(0, 0)],
            [(0, 0)],
            [(0, 0)],
          ]);
          if (shared && pipelined) {
            expect(dut.routers[1].allocatedOutputVcs[2].value, LogicValue.one);
            expect(
                dut.routers[1].allocatedOutputVcs.getRange(0, 2).value.toInt(),
                0);
          }
          expect(_word(dut.sink.data.data), 0x111);
          for (var cycle = 0; cycle < 4; cycle++) {
            await run.tick();
          }
          await run.tick(() => dut.sink.ready.inject(1));
          bool otherCompleted() => run.sourceReplies.contains(
              (vc: 0, generation: 0, resolution: false, aborted: false));
          if (!shared) {
            await run.until(otherCompleted, 'Other VC completed before fence');
            expect(dut.routers.first.inputVcOccupancies[1].value.toInt(), 0);
            await run.flit(1, 0, fence: true);
          }
          await run.until(() {
            final link = dut.tx.last.forward;
            return _high(link.valid) && _high(link.data.data.isFence);
          }, 'In-band fence reached stalled terminal link');
          for (var cycle = 0; cycle < 4; cycle++) {
            await run.tick();
            expect(dut.endpoint.cleanupPendingVcs.value.toInt(), 0);
            expect(
                dut.routers.first.allocatedOutputVcs[0].value, LogicValue.one);
          }
          await run.tick(() => dut.enableTerminalFence.inject(1));
          await run.until(
              () => _high(dut.endpoint.cleanupPendingVcs[0]), 'Terminal fence');
          await run.until(otherCompleted, 'Other VC completed during recovery');
          expect(run.terminalWords, [(0, 0x111), (1, 0x322)]);
          expect(run.credited.last[0], 1);
          expect(dut.routers.first.inputVcOccupancies[1].value.toInt(), 0);
          expect(run.rootReleased[1], 1 + oldBodies);
          expect(run.credited.first[0], flitsBeforeAbort - 1);
          expect(run.freed.first[0], flitsBeforeAbort,
              reason: 'The middle router returned the discarded body slot.');
          for (var cycle = 0; cycle < 4; cycle++) {
            await run.tick();
            expect(dut.routers.first.allocatedOutputVcs.value.toInt(), 1);
            expect(run.sourceReplies.where((e) => e.vc == 1 && !e.resolution),
                isEmpty);
          }

          await run.tick(() {
            dut.source.completions.ready.inject(0);
            dut.cleanupDone.inject(1);
          });
          await run.until(() => _high(dut.source.completions.valid),
              'End-to-end abort acknowledgement offered');
          expect(_reply(dut.source.completions.data),
              (vc: 1, generation: 0, resolution: false, aborted: true));
          for (var cycle = 0; cycle < 4; cycle++) {
            await run.tick();
            expect(dut.routers.first.allocatedOutputVcs.value.toInt(), 1);
          }
          await run.tick(() => dut.source.completions.ready.inject(1));

          await run.flit(1, 0x366);
          await run.until(() => _high(dut.routers.first.creditLimitedOutputs),
              'Replacement waited for the old packet slot return');
          expect(run.transferred.first[0], flitsBeforeAbort);
          expect(run.credited.first[0], flitsBeforeAbort - 1);
          await run.tick(() {
            dut.enableFirstCredit.inject(1);
            dut.enableSecondCredit.inject(1);
          });
          await run.until(
              () => run.sourceReplies.contains(
                  (vc: 1, generation: 1, resolution: false, aborted: false)),
              'Replacement completed on the reused VC');
          expect(run.terminalWords, [(0, 0x111), (1, 0x322), (0, 0x366)]);
          expect(
              run.forwarded.map((beats) => beats
                  .where((beat) => beat.fence)
                  .map((beat) => beat.vc)
                  .toList()),
              everyElement([0]));
          await run.until(
              () => List.generate(
                      3,
                      (hop) =>
                          run.credited[hop][0] == run.transferred[hop][0] &&
                          run.credited[hop][1] == run.transferred[hop][1])
                  .every((v) => v),
              'Each data-slot return arrived exactly once');
        } finally {
          await Simulator.endSimulation();
        }
        if (run.replay) {
          checkIverilogVector(dut, run.vectors);
        }
      });
    }
  }

  test('late buffered abort resolves without fencing a completed VC', () async {
    final dut = _Network(shared: true, pipelined: true);
    final run = _Run(dut);
    await run.start();
    try {
      await run.tick(() {
        dut.reset.inject(0);
        dut.enableTerminalAbort.inject(0);
        dut.enableTerminalReply.inject(0);
      });
      await run.flit(1, 0x311);
      const normal = (vc: 0, generation: 0, resolution: false, aborted: false);
      await run.until(() => run.terminalReplies.contains(normal),
          'Terminal already completed the tail into its return buffer');

      await run.abort(1, 0);
      await run.until(() => run.acceptedAborts.last.isNotEmpty,
          'The last abort is outstanding in its independent request buffer');
      expect(run.sourceReplies, [
        (vc: 1, generation: 0, resolution: true, aborted: true),
      ]);
      await run.flit(1, 0, fence: true);
      await run.tick(() => dut.enableTerminalReply.inject(1));
      await run.until(() => run.deliveredTerminalReplies.contains(normal),
          'Normal completion passed the still-buffered request');
      for (var cycle = 0; cycle < 10; cycle++) {
        await run.tick();
        expect(run.sourceReplies.where((reply) => !reply.resolution), isEmpty);
        expect(dut.routers.last.allocatedOutputVcs.value.toInt(), 1);
        expect(dut.endpoint.abortingVcs.value.toInt(), 0);
      }

      await run.tick(() => dut.enableTerminalAbort.inject(1));
      const rejected = (vc: 0, generation: 0, resolution: true, aborted: false);
      await run.until(() => run.deliveredTerminalReplies.contains(rejected),
          'Late request resolved negatively for the old generation');
      await run.until(
          () => run.sourceReplies.contains(
              (vc: 1, generation: 0, resolution: false, aborted: false)),
          'Normal completion won the end-to-end race');
      expect(run.forwarded.last.where((beat) => beat.fence), isEmpty);

      for (final (generation, word) in [(1, 0x322), (0, 0x333)]) {
        await run.flit(1, word);
        final completions = generation == 1 ? 2 : 3;
        await run.until(
            () =>
                run.sourceReplies.where((e) => !e.resolution).length ==
                completions,
            'New packet completed after buffered abort settled');
        expect(run.sourceReplies.last,
            (vc: 1, generation: generation, resolution: false, aborted: false));
      }
      expect(run.terminalWords, [(0, 0x311), (0, 0x322), (0, 0x333)]);
      expect(
          run.terminalReplies
              .where((e) => !e.resolution)
              .map((e) => e.generation),
          [0, 1, 0]);

      await run.abort(1, 1);
      expect(run.sourceReplies.last,
          (vc: 1, generation: 1, resolution: true, aborted: true));
      await run.flit(1, 0, fence: true);
      await run.until(
          () => run.sourceReplies.contains(
              (vc: 1, generation: 1, resolution: false, aborted: true)),
          'Abort before a first flit finishes locally');
      expect(run.acceptedAborts.map((aborts) => aborts.length), [1, 1, 1]);
    } finally {
      await Simulator.endSimulation();
    }
  });

  test('reset clears buffered aborts and delayed credits', () async {
    final dut = _Network(shared: false, pipelined: true);
    final run = _Run(dut);
    await run.start();
    try {
      await run.tick(() {
        dut.reset.inject(0);
        dut.enableTerminalAbort.inject(0);
        dut.enableFirstCredit.inject(0);
      });
      await run.flit(1, 0x111);
      await run.until(() => run.terminalWords.isNotEmpty, 'Old partial packet');
      await run.abort(1, 0);
      await run.until(() => run.acceptedAborts.last.isNotEmpty,
          'An abort was buffered before reset');
      expect(run.freed.first[0], 1);
      expect(run.credited.first[0], 0);
      await run.flit(1, 0, fence: true);
      await run.tick(() => dut.reset.inject(1));
      run.resetAccounting();
      await run.tick(() {
        dut.reset.inject(0);
        dut.enableTerminalAbort.inject(1);
        dut.enableFirstCredit.inject(1);
      });
      expect(dut.routers.map((router) => router.abortingInputVcs.value.toInt()),
          [0, 0, 0]);
      expect(dut.endpoint.abortingVcs.value.toInt(), 0);
      await run.flit(1, 0x366);
      await run.until(() => run.sourceReplies.any((reply) => !reply.resolution),
          'Fresh generation zero packet recovered after reset');
      expect(run.sourceReplies.where((reply) => !reply.resolution), [
        (vc: 1, generation: 0, resolution: false, aborted: false),
      ]);
      expect(run.terminalWords, [(0, 0x111), (0, 0x366)]);
      expect(run.terminalReplies, [
        (vc: 0, generation: 0, resolution: false, aborted: false),
      ]);
    } finally {
      await Simulator.endSimulation();
    }
  });
}
