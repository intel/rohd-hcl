// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_tag_translator_test.dart
// TileLink-shaped integration coverage for neutral tag translation.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

List<Logic> _highestFreeTag(
        {required List<Logic> available,
        required Logic accepted,
        required Logic clk,
        required Logic reset,
        required String name}) =>
    [available[0] & ~available[1], available[1]];

class _TinyTileLinkA extends LogicStructure {
  Logic get opcode => elements[0];
  Logic get address => elements[1];

  _TinyTileLinkA()
      : super(
            [Logic(name: 'opcode', width: 3), Logic(name: 'address', width: 8)],
            name: 'tiny_tl_a');

  _TinyTileLinkA._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _TinyTileLinkA clone({String? name}) =>
      _TinyTileLinkA._clone(this, name: name);
}

class _TinyTileLinkD extends LogicStructure {
  Logic get data => elements[0];
  Logic get denied => elements[1];

  _TinyTileLinkD()
      : super([Logic(name: 'data', width: 8), Logic(name: 'denied')],
            name: 'tiny_tl_d');

  _TinyTileLinkD._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _TinyTileLinkD clone({String? name}) =>
      _TinyTileLinkD._clone(this, name: name);
}

Logic _responseCompletesWhenDenied(_TinyTileLinkD response) => response.denied;

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('maps tiny TileLink sources through compact request and response tags',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstreamRequests = ReadyAndValidInterface<Tagged<_TinyTileLinkA>>(
        Tagged(_TinyTileLinkA(), tagWidth: 4));
    final downstreamRequests = ReadyAndValidInterface<Tagged<_TinyTileLinkA>>(
        Tagged(_TinyTileLinkA(), tagWidth: 1));
    final downstreamResponses = ReadyAndValidInterface<Tagged<_TinyTileLinkD>>(
        Tagged(_TinyTileLinkD(), tagWidth: 1));
    final upstreamResponses = ReadyAndValidInterface<Tagged<_TinyTileLinkD>>(
        Tagged(_TinyTileLinkD(), tagWidth: 4));
    final translator = ReadyValidTagTranslator<_TinyTileLinkA, _TinyTileLinkD>(
        clk: clk,
        reset: reset,
        upstreamRequests: upstreamRequests,
        downstreamRequests: downstreamRequests,
        downstreamResponses: downstreamResponses,
        upstreamResponses: upstreamResponses,
        maxInFlight: 2);
    await translator.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstreamRequests.valid.inject(0);
    downstreamRequests.ready.inject(1);
    downstreamResponses.valid.inject(0);
    upstreamResponses.ready.inject(1);
    await clk.nextPosedge;
    reset.inject(0);

    upstreamRequests.data.tag.inject(9);
    upstreamRequests.data.data.opcode.inject(4);
    upstreamRequests.data.data.address.inject(0x44);
    upstreamRequests.valid.inject(1);
    await clk.nextPosedge;
    expect(downstreamRequests.valid.previousValue, LogicValue.one);
    expect(downstreamRequests.data.tag.previousValue, LogicValue.zero);
    expect(downstreamRequests.data.data.address.previousValue,
        LogicValue.ofInt(0x44, 8));

    upstreamRequests.valid.inject(0);
    downstreamResponses.data.tag.inject(0);
    downstreamResponses.data.data.data.inject(0xaa);
    downstreamResponses.data.data.denied.inject(0);
    downstreamResponses.valid.inject(1);
    upstreamRequests.data.tag.inject(3);
    upstreamRequests.data.data.address.inject(0x55);
    upstreamRequests.valid.inject(1);
    await clk.nextPosedge;
    expect(upstreamResponses.valid.previousValue, LogicValue.one);
    expect(upstreamResponses.data.tag.previousValue, LogicValue.ofInt(9, 4));
    expect(upstreamResponses.data.data.data.previousValue,
        LogicValue.ofInt(0xaa, 8));
    expect(downstreamRequests.data.tag.previousValue, LogicValue.zero);
    expect(downstreamRequests.data.data.address.previousValue,
        LogicValue.ofInt(0x55, 8));
    await Simulator.endSimulation();
  });

  test('uses an injected compact-tag allocation generator', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstreamRequests = ReadyAndValidInterface<Tagged<_TinyTileLinkA>>(
        Tagged(_TinyTileLinkA(), tagWidth: 4));
    final downstreamRequests = ReadyAndValidInterface<Tagged<_TinyTileLinkA>>(
        Tagged(_TinyTileLinkA(), tagWidth: 1));
    final downstreamResponses = ReadyAndValidInterface<Tagged<_TinyTileLinkD>>(
        Tagged(_TinyTileLinkD(), tagWidth: 1));
    final upstreamResponses = ReadyAndValidInterface<Tagged<_TinyTileLinkD>>(
        Tagged(_TinyTileLinkD(), tagWidth: 4));
    final translator = ReadyValidTagTranslator<_TinyTileLinkA, _TinyTileLinkD>(
        clk: clk,
        reset: reset,
        upstreamRequests: upstreamRequests,
        downstreamRequests: downstreamRequests,
        downstreamResponses: downstreamResponses,
        upstreamResponses: upstreamResponses,
        maxInFlight: 2,
        allocationGenerator: _highestFreeTag,
        allocationPolicyName: 'highestFree');
    await translator.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstreamRequests.valid.inject(0);
    downstreamRequests.ready.inject(1);
    downstreamResponses.valid.inject(0);
    upstreamResponses.ready.inject(1);
    await clk.nextPosedge;
    reset.inject(0);
    upstreamRequests.data.tag.inject(7);
    upstreamRequests.valid.inject(1);
    await clk.nextPosedge;
    expect(downstreamRequests.data.tag.previousValue, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('allocates only compact tags from the selected domain', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requestDomain = Logic();
    final upstreamRequests = ReadyAndValidInterface<Tagged<_TinyTileLinkA>>(
        Tagged(_TinyTileLinkA(), tagWidth: 4));
    final downstreamRequests = ReadyAndValidInterface<Tagged<_TinyTileLinkA>>(
        Tagged(_TinyTileLinkA(), tagWidth: 1));
    final downstreamResponses = ReadyAndValidInterface<Tagged<_TinyTileLinkD>>(
        Tagged(_TinyTileLinkD(), tagWidth: 1));
    final upstreamResponses = ReadyAndValidInterface<Tagged<_TinyTileLinkD>>(
        Tagged(_TinyTileLinkD(), tagWidth: 4));
    final translator = ReadyValidTagTranslator<_TinyTileLinkA, _TinyTileLinkD>(
        clk: clk,
        reset: reset,
        upstreamRequests: upstreamRequests,
        downstreamRequests: downstreamRequests,
        downstreamResponses: downstreamResponses,
        upstreamResponses: upstreamResponses,
        maxInFlight: 2,
        requestDomain: requestDomain,
        compactTagDomains: [0, 1]);
    await translator.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstreamRequests.valid.inject(0);
    downstreamRequests.ready.inject(1);
    downstreamResponses.valid.inject(0);
    upstreamResponses.ready.inject(1);
    await clk.nextPosedge;
    reset.inject(0);

    requestDomain.inject(1);
    upstreamRequests.data.tag.inject(9);
    upstreamRequests.valid.inject(1);
    await clk.nextPosedge;
    expect(downstreamRequests.data.tag.previousValue, LogicValue.one);

    requestDomain.inject(0);
    upstreamRequests.data.tag.inject(3);
    await clk.nextPosedge;
    upstreamRequests.valid.inject(0);
    expect(downstreamRequests.data.tag.previousValue, LogicValue.zero);
    expect(translator.invalidRequestDomain.previousValue, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('retains a compact tag through non-final response beats', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstreamRequests = ReadyAndValidInterface<Tagged<_TinyTileLinkA>>(
        Tagged(_TinyTileLinkA(), tagWidth: 4));
    final downstreamRequests = ReadyAndValidInterface<Tagged<_TinyTileLinkA>>(
        Tagged(_TinyTileLinkA(), tagWidth: 1));
    final downstreamResponses = ReadyAndValidInterface<Tagged<_TinyTileLinkD>>(
        Tagged(_TinyTileLinkD(), tagWidth: 1));
    final upstreamResponses = ReadyAndValidInterface<Tagged<_TinyTileLinkD>>(
        Tagged(_TinyTileLinkD(), tagWidth: 4));
    final translator = ReadyValidTagTranslator<_TinyTileLinkA, _TinyTileLinkD>(
        clk: clk,
        reset: reset,
        upstreamRequests: upstreamRequests,
        downstreamRequests: downstreamRequests,
        downstreamResponses: downstreamResponses,
        upstreamResponses: upstreamResponses,
        maxInFlight: 1,
        responseCompletion: _responseCompletesWhenDenied,
        responseCompletionName: 'whenDenied');
    await translator.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstreamRequests.valid.inject(0);
    downstreamRequests.ready.inject(1);
    downstreamResponses.valid.inject(0);
    upstreamResponses.ready.inject(1);
    await clk.nextPosedge;
    reset.inject(0);

    upstreamRequests.data.tag.inject(9);
    upstreamRequests.valid.inject(1);
    await clk.nextPosedge;
    upstreamRequests.valid.inject(0);

    downstreamResponses.data.tag.inject(0);
    downstreamResponses.data.data.denied.inject(0);
    downstreamResponses.valid.inject(1);
    await clk.nextPosedge;
    downstreamResponses.valid.inject(0);
    expect(upstreamResponses.valid.previousValue, LogicValue.one);

    upstreamRequests.data.tag.inject(3);
    upstreamRequests.valid.inject(1);
    await clk.nextPosedge;
    upstreamRequests.valid.inject(0);
    expect(downstreamRequests.valid.previousValue, LogicValue.zero);

    downstreamResponses.data.data.denied.inject(1);
    downstreamResponses.valid.inject(1);
    await clk.nextPosedge;
    downstreamResponses.valid.inject(0);
    upstreamRequests.valid.inject(1);
    await clk.nextPosedge;
    upstreamRequests.valid.inject(0);
    expect(downstreamRequests.valid.previousValue, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('cancels a caller tag, reuses capacity, and rejects its stale response',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final cancellation =
        ReadyAndValidInterface<TagCancel>(TagCancel(tagWidth: 4));
    final upstreamRequests = ReadyAndValidInterface<Tagged<_TinyTileLinkA>>(
        Tagged(_TinyTileLinkA(), tagWidth: 4));
    final downstreamRequests = ReadyAndValidInterface<Tagged<_TinyTileLinkA>>(
        Tagged(_TinyTileLinkA(), tagWidth: 1));
    final downstreamResponses = ReadyAndValidInterface<Tagged<_TinyTileLinkD>>(
        Tagged(_TinyTileLinkD(), tagWidth: 1));
    final upstreamResponses = ReadyAndValidInterface<Tagged<_TinyTileLinkD>>(
        Tagged(_TinyTileLinkD(), tagWidth: 4));
    final translator = ReadyValidTagTranslator<_TinyTileLinkA, _TinyTileLinkD>(
        clk: clk,
        reset: reset,
        upstreamRequests: upstreamRequests,
        downstreamRequests: downstreamRequests,
        downstreamResponses: downstreamResponses,
        upstreamResponses: upstreamResponses,
        maxInFlight: 1,
        cancellation: cancellation);
    await translator.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstreamRequests.valid.inject(0);
    downstreamRequests.ready.inject(1);
    downstreamResponses.valid.inject(0);
    upstreamResponses.ready.inject(1);
    cancellation.valid.inject(0);
    cancellation.data.reason.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstreamRequests.data.tag.inject(9);
    upstreamRequests.valid.inject(1);
    await clk.nextPosedge;
    upstreamRequests.valid.inject(0);

    cancellation.data.tag.inject(9);
    cancellation.valid.inject(1);
    await clk.nextPosedge;
    cancellation.valid.inject(0);
    expect(translator.cancelAccepted.previousValue, LogicValue.one);

    upstreamRequests.data.tag.inject(3);
    upstreamRequests.valid.inject(1);
    await clk.nextPosedge;
    upstreamRequests.valid.inject(0);
    expect(downstreamRequests.valid.previousValue, LogicValue.zero);

    // A delayed response drains the quarantined mapping without reaching
    // the caller or becoming an invalid response.
    downstreamResponses.data.tag.inject(0);
    downstreamResponses.valid.inject(1);
    await clk.nextPosedge;
    downstreamResponses.valid.inject(0);
    expect(translator.canceledResponse.previousValue, LogicValue.one);
    expect(translator.invalidResponse.previousValue, LogicValue.zero);

    upstreamRequests.data.tag.inject(3);
    upstreamRequests.valid.inject(1);
    await clk.nextPosedge;
    upstreamRequests.valid.inject(0);
    expect(downstreamRequests.valid.previousValue, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('quarantines a timed-out mapping until its stale response drains',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstreamRequests = ReadyAndValidInterface<Tagged<_TinyTileLinkA>>(
        Tagged(_TinyTileLinkA(), tagWidth: 4));
    final downstreamRequests = ReadyAndValidInterface<Tagged<_TinyTileLinkA>>(
        Tagged(_TinyTileLinkA(), tagWidth: 1));
    final downstreamResponses = ReadyAndValidInterface<Tagged<_TinyTileLinkD>>(
        Tagged(_TinyTileLinkD(), tagWidth: 1));
    final upstreamResponses = ReadyAndValidInterface<Tagged<_TinyTileLinkD>>(
        Tagged(_TinyTileLinkD(), tagWidth: 4));
    final translator = ReadyValidTagTranslator<_TinyTileLinkA, _TinyTileLinkD>(
        clk: clk,
        reset: reset,
        upstreamRequests: upstreamRequests,
        downstreamRequests: downstreamRequests,
        downstreamResponses: downstreamResponses,
        upstreamResponses: upstreamResponses,
        maxInFlight: 1,
        timeoutCycles: 2);
    await translator.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstreamRequests.valid.inject(0);
    downstreamRequests.ready.inject(1);
    downstreamResponses.valid.inject(0);
    upstreamResponses.ready.inject(1);
    await clk.nextPosedge;
    reset.inject(0);

    upstreamRequests.data.tag.inject(9);
    upstreamRequests.valid.inject(1);
    await clk.nextPosedge;
    upstreamRequests.valid.inject(0);
    await clk.nextPosedge;
    await clk.nextPosedge;
    expect(translator.timedOut.previousValue, LogicValue.one);
    expect(translator.timedOutCompactTags.previousValue, LogicValue.one);
    expect(translator.timedOutCallerTag.previousValue, LogicValue.ofInt(9, 4));

    upstreamRequests.data.tag.inject(3);
    upstreamRequests.valid.inject(1);
    await clk.nextPosedge;
    upstreamRequests.valid.inject(0);
    expect(downstreamRequests.valid.previousValue, LogicValue.zero);

    downstreamResponses.data.tag.inject(0);
    downstreamResponses.valid.inject(1);
    await clk.nextPosedge;
    downstreamResponses.valid.inject(0);
    expect(translator.canceledResponse.previousValue, LogicValue.one);
    expect(translator.timedOutResponse.previousValue, LogicValue.one);

    upstreamRequests.valid.inject(1);
    await clk.nextPosedge;
    upstreamRequests.valid.inject(0);
    expect(downstreamRequests.valid.previousValue, LogicValue.one);
    await Simulator.endSimulation();
  });
}
