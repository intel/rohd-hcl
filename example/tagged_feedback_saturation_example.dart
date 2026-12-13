// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_feedback_saturation_example.dart
// Demonstrates progress with a full tag pool and a bounded feedback path.
//
// 2026 December 3
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

const _tagCount = 2;
const _tagWidth = 1;
const _fullMask = (1 << _tagCount) - 1;
const _workWidth = 2;
const _nextPass = 2;
const _resultMarker = 4;
const _stallCycles = 4;
const _progressLimit = 8;

Logic _work() => Logic(name: 'work', width: _workWidth);

Logic _proof() => Logic(name: 'proof', width: _workWidth + 1);

Tagged<Logic> _taggedWork() => Tagged(_work(), tagWidth: _tagWidth);

JoinedPayload<Logic, Logic> _pair() => JoinedPayload(_work(), _proof());

class _FeedbackLoop extends Module {
  _FeedbackLoop({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Logic> seed,
    required List<Logic> mayComplete,
    required ReadyValidInterface<JoinedPayload<Logic, Logic>> result,
    required bool buffered,
  }) {
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final seeds = addPairInterface(seed, PairRole.consumer,
        uniquify: (original) => 'seed_$original');
    final results = addPairInterface(result, PairRole.provider,
        uniquify: (original) => 'result_$original');
    final completionMasks = [
      for (final (branch, mask) in mayComplete.indexed)
        addInput('mayComplete$branch', mask, width: 2),
    ];

    final feedback = IrrevocableReadyValidInterface(_work());
    final nextWork = IrrevocableReadyValidInterface(_work());
    ReadyValidPolicyMux(
      clk: localClk,
      reset: localReset,
      upstreams: [seeds, feedback],
      downstream: nextWork,
      policy: roundRobinArbitrationPolicy,
      retentionPolicy: ArbitrationRetentionPolicy.holdUntilAccepted,
    );
    final allocate = IrrevocableReadyValidInterface(Logic(name: 'index'));
    final retire = ReadyAndValidInterface(TagRelease(tagWidth: _tagWidth));
    final release =
        IrrevocableReadyValidInterface(TagRelease(tagWidth: _tagWidth));
    final pool = ReadyValidIndexPool(
        clk: localClk,
        reset: localReset,
        allocation: allocate,
        release: release,
        capacity: _tagCount);
    // Both versions cut the same-edge release-to-allocation path. The pool
    // always accepts a release, so this register can take one every cycle.
    ReadyValidRegister(
        clk: localClk,
        reset: localReset,
        upstream: retire,
        downstream: release);

    final tagged = IrrevocableReadyValidInterface(_taggedWork());
    ReadyValidTagAllocator(
        upstream: nextWork, allocation: allocate, downstream: tagged);
    final branches = [
      for (var branch = 0; branch < 2; branch++)
        IrrevocableReadyValidInterface(_taggedWork()),
    ];
    final forkInput = IrrevocableReadyValidInterface(_taggedWork());
    final reserve = ValidThenReadyInterface(Logic(name: 'index'));
    ReadyValidSelectiveFork(
        clk: localClk,
        reset: localReset,
        upstream: forkInput,
        downstreams: branches,
        selection: Const(3, width: 2));
    reserve.data <= tagged.data.tag;
    reserve.valid <= tagged.valid & forkInput.ready;
    forkInput.data <= tagged.data;
    forkInput.valid <= tagged.valid & reserve.ready;
    tagged.ready <= reserve.ready & forkInput.ready;

    final operands = [
      ValidThenReadyInterface(_taggedWork()),
      ValidThenReadyInterface(Tagged(_proof(), tagWidth: _tagWidth)),
    ];
    for (final (branch, input) in branches.indexed) {
      // Separate job mailboxes let either job finish first in either branch.
      final mailboxes = [
        for (var job = 0; job < 2; job++)
          IrrevocableReadyValidInterface(_taggedWork()),
      ];
      ReadyValidDemux(
          upstream: input, downstreams: mailboxes, select: input.data.data[0]);
      final replies = [
        for (final (job, mailbox) in mailboxes.indexed)
          _worker(localClk, localReset, mailbox, completionMasks[branch][job],
              markResult: branch == 1),
      ];
      ReadyValidRoundRobinMux(
          clk: localClk,
          reset: localReset,
          upstreams: replies,
          downstream: operands[branch]);
      addOutput('operand${branch}Accepted') <= operands[branch].accepted;
      addOutput('operand${branch}Work', width: _workWidth) <=
          operands[branch].data.data.getRange(0, _workWidth);
    }

    final joined =
        IrrevocableReadyValidInterface(Tagged(_pair(), tagWidth: _tagWidth));
    final join = ReadyValidTaggedJoin(
        clk: localClk,
        reset: localReset,
        reserve: reserve,
        first: operands[0],
        second: operands[1],
        downstream: joined,
        capacity: _tagCount);

    final continuation =
        buffered ? IrrevocableReadyValidInterface(_work()) : feedback;
    if (buffered) {
      ReadyValidRegister(
          clk: localClk,
          reset: localReset,
          upstream: continuation,
          downstream: feedback);
    }
    final work = joined.data.data.first;
    final done = work[1];
    continuation.valid <= joined.valid & ~done;
    continuation.data <= work | Const(_nextPass, width: _workWidth);
    results.valid <= joined.valid & done;
    results.data <= joined.data.data;
    joined.ready <= mux(done, results.ready, continuation.ready);
    retire.data.tag <= joined.data.tag;
    retire.valid <= joined.accepted;

    addOutput('allocatedMask', width: _tagCount) <= pool.allocatedMask;
    addOutput('reservedTags', width: _tagCount) <= join.reservedTags;
    addOutput('launched') <= tagged.accepted;
    addOutput('launchTag') <= tagged.data.tag;
    addOutput('launchWork', width: _workWidth) <= tagged.data.data;
    addOutput('pairValid') <= joined.valid;
    addOutput('paired') <= joined.accepted;
    addOutput('pairTag') <= joined.data.tag;
    addOutput('pairWork', width: _workWidth) <= work;
    addOutput('pairProof', width: _workWidth + 1) <= joined.data.data.second;
    addOutput('released') <= release.accepted;
    addOutput('releaseTag') <= release.data.tag;
    addOutput('fault') <=
        pool.invalidRelease |
            pool.doubleRelease |
            join.invalidFirst |
            join.invalidSecond |
            join.invalidReservation |
            (retire.valid & ~retire.ready);
  }
}

ReadyValidInterface<Tagged<Logic>> _worker(
  Logic clk,
  Logic reset,
  ReadyValidInterface<Tagged<Logic>> input,
  Logic mayComplete, {
  required bool markResult,
}) {
  final pending = IrrevocableReadyValidInterface(_taggedWork());
  ReadyValidRegister(
      clk: clk, reset: reset, upstream: input, downstream: pending);
  final reply = ValidThenReadyInterface(
      markResult ? Tagged(_proof(), tagWidth: _tagWidth) : _taggedWork());
  reply.valid <= pending.valid & mayComplete;
  pending.ready <= reply.ready & mayComplete;
  reply.data.tag <= pending.data.tag;
  final width = reply.data.data.width;
  reply.data.data <=
      (markResult
          ? pending.data.data.zeroExtend(width) |
              Const(_resultMarker, width: width)
          : pending.data.data);
  return reply;
}

void _check(bool condition, String message) {
  if (!condition) {
    throw StateError(message);
  }
}

Future<void> _demonstrate(
    {required bool buffered, required bool noPrint}) async {
  await Simulator.reset();
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final seed = IrrevocableReadyValidInterface(_work());
  final mayComplete = [Logic(width: 2), Logic(width: 2)];
  final result = IrrevocableReadyValidInterface(_pair());
  final loop = _FeedbackLoop(
      clk: clk,
      reset: reset,
      seed: seed,
      mayComplete: mayComplete,
      result: result,
      buffered: buffered);
  await loop.build();
  final simulation = Simulator.run();

  int before(String port) => loop.output(port).previousValue!.toInt();
  int now(String port) => loop.output(port).value.toInt();
  final live = <int, int>{};
  final retirePending = <int>{};
  final launched = <int>{};
  final finished = <int>[];
  var releaseCount = 0;
  var pairedCount = 0;
  var feedbackWhileFull = false;

  int mask(Iterable<int> tags) =>
      tags.fold(0, (bits, tag) => bits | (1 << tag));

  Future<void> step() async {
    await clk.nextPosedge;
    _check(before('fault') == 0, 'Lost a release or received an illegal tag.');
    if (before('paired') == 1) {
      final tag = before('pairTag');
      final work = before('pairWork');
      _check(live[tag] == work && retirePending.add(tag),
          'Pair for work $work did not retire exactly once from tag $tag.');
      _check(before('pairProof') == (_resultMarker | work),
          'The joined operands came from different jobs.');
      pairedCount++;
      if (work < _nextPass && before('allocatedMask') == _fullMask) {
        feedbackWhileFull = true;
      }
    }
    if (before('released') == 1) {
      final tag = before('releaseTag');
      _check(retirePending.remove(tag) && live.remove(tag) != null,
          'Tag $tag was released without a matching retirement.');
      releaseCount++;
    }
    if (before('launched') == 1) {
      final tag = before('launchTag');
      final work = before('launchWork');
      _check(!live.containsKey(tag) && launched.add(work),
          'Reused live tag $tag or launched work $work twice.');
      live[tag] = work;
    }
    if (result.valid.previousValue == LogicValue.one &&
        result.ready.previousValue == LogicValue.one) {
      finished.add(result.data.first.previousValue!.toInt());
    }
    _check(
        now('allocatedMask') == mask(live.keys) &&
            now('reservedTags') ==
                mask(live.keys.where((tag) => !retirePending.contains(tag))),
        'The pool, join, and release register disagree on ownership.');
  }

  Future<void> returnOperands(int? left, int? right) async {
    final work = [left, right];
    for (final (branch, value) in work.indexed) {
      mayComplete[branch].inject(value == null ? 0 : 1 << (value & 1));
    }
    await step();
    for (final (branch, value) in work.indexed) {
      final accepted = before('operand${branch}Accepted') == 1;
      _check(
          accepted == (value != null) &&
              (!accepted || before('operand${branch}Work') == value),
          'Branch $branch did not return the requested work $value.');
      mayComplete[branch].inject(0);
    }
  }

  try {
    reset.inject(1);
    seed.valid.inject(0);
    seed.data.inject(0);
    result.ready.inject(1);
    for (final mask in mayComplete) {
      mask.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    seed.valid.inject(1);
    for (final work in [0, 1]) {
      seed.data.inject(work);
      await step();
      _check(seed.ready.previousValue == LogicValue.one,
          'The loop failed to accept seed $work.');
    }
    seed.valid.inject(0);
    await step();
    _check(live.length == _tagCount && now('reservedTags') == _fullMask,
        'The example did not saturate both tag slots.');

    await returnOperands(0, 1);
    _check(now('pairValid') == 0, 'Crossed operands must not form a pair.');
    await returnOperands(1, null);
    _check(now('pairValid') == 1 && now('pairWork') == 1,
        'B0 must become the first complete pair, with both tags live.');
    await returnOperands(null, 0);

    if (!buffered) {
      for (var cycle = 0; cycle < _stallCycles; cycle++) {
        await step();
        _check(
            now('pairValid') == 1 &&
                now('pairWork') == 1 &&
                now('allocatedMask') == _fullMask &&
                launched.length == _tagCount &&
                pairedCount == 0 &&
                releaseCount == 0,
            'Direct feedback did not exhibit the expected circular wait.');
      }
      if (!noPrint) {
        stdout
            .writeln('Direct feedback: 2/2 tags live, no retirement or release '
                'for $_stallCycles cycles despite a ready result sink.');
      }
      return;
    }

    for (var cycle = 0;
        cycle < _progressLimit && launched.length < 4;
        cycle++) {
      await step();
    }
    _check(
        feedbackWhileFull &&
            launched.containsAll([2, 3]) &&
            pairedCount == 2 &&
            releaseCount == 2 &&
            live.length == _tagCount,
        'The feedback slot did not unlock the next two launches.');
    await step();

    result.ready.inject(0);
    await returnOperands(2, 3);
    await returnOperands(3, null);
    await returnOperands(null, 2);
    for (var cycle = 0; cycle < _stallCycles; cycle++) {
      await step();
      _check(
          result.valid.value == LogicValue.one &&
              result.data.first.value.toInt() == 3 &&
              result.data.second.value.toInt() == (_resultMarker | 3) &&
              now('allocatedMask') == _fullMask &&
              releaseCount == 2,
          'A stalled final pair changed or released its tag early.');
    }
    result.ready.inject(1);
    for (var cycle = 0; cycle < _progressLimit && live.isNotEmpty; cycle++) {
      await step();
    }
    _check(
        finished.length == 2 &&
            finished.first == 3 &&
            finished.last == 2 &&
            launched.length == 4 &&
            pairedCount == 4 &&
            releaseCount == 4 &&
            live.isEmpty &&
            retirePending.isEmpty,
        'Expected B1 then A1 and one release for each of the four launches.');
    if (!noPrint) {
      stdout.writeln(
          'One feedback slot: first pair retired with 2/2 tags live. '
          'After the sink stall: B1, A1; 4 launches, 4 releases, 0 live tags.');
    }
  } finally {
    await Simulator.endSimulation();
    await simulation;
  }
}

/// Runs the same saturated workload with direct and buffered feedback.
Future<void> main({bool noPrint = false}) async {
  await _demonstrate(buffered: false, noPrint: noPrint);
  await _demonstrate(buffered: true, noPrint: noPrint);
}
