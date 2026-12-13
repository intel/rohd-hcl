// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_request_response_router_test.dart
// Tests ordered ready/valid request arbitration and response routing.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Domain extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;

  _Domain(this.payloadShapeMetadata, {super.name}) : super(width: 8);

  @override
  _Domain clone({String? name}) =>
      _Domain(payloadShapeMetadata, name: name ?? this.name);
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('rejects a cyclic target-to-client response handshake', () {
    expect(
      () => ReadyValidRequestResponseRouter(
        clk: Logic(),
        reset: Logic(),
        upstreamRequests: [ReadyAndValidInterface(Logic(width: 8))],
        downstreamRequests: ReadyAndValidInterface(Logic(width: 8)),
        downstreamResponses: ReadyThenValidInterface(Logic(width: 8)),
        upstreamResponses: [ValidThenReadyInterface(Logic(width: 8))],
        maximumOutstanding: 1,
      ),
      throwsArgumentError,
    );
  });

  test('validates all request and response schemas across packed bridges', () {
    Logic domain(String name) => _Domain(name);
    Logic packed() => Logic(width: 8);

    ReadyValidRequestResponseRouter<Logic, Logic> router(
      List<Logic> requestSources,
      Logic requestTarget,
      Logic responseSource,
      List<Logic> responseTargets,
    ) =>
        ReadyValidRequestResponseRouter<Logic, Logic>(
          clk: Logic(),
          reset: Logic(),
          upstreamRequests: [
            for (final payload in requestSources)
              ReadyAndValidInterface<Logic>(payload),
          ],
          downstreamRequests: ReadyAndValidInterface<Logic>(requestTarget),
          downstreamResponses: ReadyAndValidInterface<Logic>(responseSource),
          upstreamResponses: [
            for (final payload in responseTargets)
              ReadyAndValidInterface<Logic>(payload),
          ],
          maximumOutstanding: 2,
        );

    expect(
      () => router(
        [domain('requestA'), domain('requestB')],
        packed(),
        packed(),
        [packed(), packed()],
      ),
      throwsArgumentError,
    );
    expect(
      () => router(
        [packed(), packed()],
        packed(),
        packed(),
        [domain('responseA'), domain('responseB')],
      ),
      throwsArgumentError,
    );
    expect(
      () => router(
        [domain('request'), packed()],
        packed(),
        packed(),
        [domain('response'), domain('response')],
      ),
      returnsNormally,
    );
  });

  test(
    'action core validates controls and retains independent schemas',
    () async {
      RequestResponseRouter<Logic, Logic> core({
        required Logic service,
        required List<Logic> payloads,
      }) =>
          RequestResponseRouter<Logic, Logic>(
            clk: Logic(),
            reset: Logic(),
            requestOffers: [Logic(), Logic()],
            requestPayloads: payloads,
            requestService: service,
            responseOffer: Logic(),
            responsePayload: _Domain('response'),
            responseComplete: Logic(),
            responseServices: [Logic(), Logic()],
            maximumOutstanding: 2,
          );

      expect(
        () => core(
          service: Logic(width: 2),
          payloads: [_Domain('request'), Logic(width: 8)],
        ),
        throwsArgumentError,
      );
      expect(
        () => core(
          service: Logic(),
          payloads: [_Domain('requestA'), _Domain('requestB')],
        ),
        throwsArgumentError,
      );
      final dut = core(
        service: Logic(),
        payloads: [_Domain('request'), Logic(width: 8)],
      );
      expect((dut.requestData as _Domain).payloadShapeMetadata, 'request');
      expect((dut.responseData as _Domain).payloadShapeMetadata, 'response');
      await dut.build();
    },
  );

  test('returns ordered multi-beat responses to accepted request owners',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstreamRequests = List.generate(2,
        (_) => ReadyAndValidInterface<Logic>(Logic(name: 'request', width: 8)));
    final downstreamRequest =
        ReadyAndValidInterface<Logic>(Logic(name: 'request', width: 8));
    final downstreamResponse = ReadyAndValidInterface<Frame<Logic>>(
        Frame(Logic(name: 'response', width: 8)));
    final upstreamResponses = List.generate(
        2,
        (_) => ReadyAndValidInterface<Frame<Logic>>(
            Frame(Logic(name: 'response', width: 8))));
    final router = ReadyValidRequestResponseRouter<Logic, Frame<Logic>>(
        clk: clk,
        reset: reset,
        upstreamRequests: upstreamRequests,
        downstreamRequests: downstreamRequest,
        downstreamResponses: downstreamResponse,
        upstreamResponses: upstreamResponses,
        maximumOutstanding: 3,
        responseCompletionName: 'lastBeat',
        responseCompletion: (response) => response.last);
    await router.build();
    unawaited(Simulator.run());

    reset.inject(1);
    downstreamRequest.ready.inject(1);
    downstreamResponse.valid.inject(0);
    downstreamResponse.data.data.inject(0);
    downstreamResponse.data.last.inject(0);
    for (final request in upstreamRequests) {
      request.valid.inject(0);
      request.data.inject(0);
    }
    for (final response in upstreamResponses) {
      response.ready.inject(1);
    }
    await clk.nextPosedge;
    reset.inject(0);

    upstreamRequests[0].valid.inject(1);
    upstreamRequests[0].data.inject(0x10);
    upstreamRequests[1].valid.inject(1);
    upstreamRequests[1].data.inject(0x20);
    await clk.nextPosedge;
    expect(downstreamRequest.data.previousValue, LogicValue.ofInt(0x10, 8));
    expect(upstreamRequests[0].ready.previousValue, LogicValue.one);
    expect(upstreamRequests[1].ready.previousValue, LogicValue.zero);
    upstreamRequests[0].valid.inject(0);
    await clk.nextPosedge;
    expect(downstreamRequest.data.previousValue, LogicValue.ofInt(0x20, 8));
    expect(upstreamRequests[1].ready.previousValue, LogicValue.one);
    upstreamRequests[1].valid.inject(0);
    expect(router.outstanding.value.toInt(), 2);

    upstreamResponses[0].ready.inject(0);
    downstreamResponse.valid.inject(1);
    downstreamResponse.data.data.inject(0xa0);
    downstreamResponse.data.last.inject(0);
    await clk.nextPosedge;
    expect(downstreamResponse.ready.previousValue, LogicValue.zero);
    expect(upstreamResponses[0].valid.previousValue, LogicValue.one);
    expect(upstreamResponses[1].valid.previousValue, LogicValue.zero);
    expect(router.outstanding.value.toInt(), 2);

    upstreamResponses[0].ready.inject(1);
    await clk.nextPosedge;
    downstreamResponse.data.data.inject(0xa1);
    downstreamResponse.data.last.inject(1);
    await clk.nextPosedge;
    expect(upstreamResponses[0].data.data.previousValue,
        LogicValue.ofInt(0xa1, 8));
    expect(router.outstanding.value.toInt(), 1);

    downstreamResponse.data.data.inject(0xb0);
    await clk.nextPosedge;
    expect(upstreamResponses[1].valid.previousValue, LogicValue.one);
    expect(upstreamResponses[1].data.data.previousValue,
        LogicValue.ofInt(0xb0, 8));
    expect(router.outstanding.value.toInt(), 0);

    await clk.nextPosedge;
    expect(router.invalidResponse.previousValue, LogicValue.one);
    expect(downstreamResponse.ready.previousValue, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('reuses a full owner queue on a final response', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requests =
        List.generate(2, (_) => ReadyAndValidInterface<Logic>(Logic(width: 8)));
    final targetRequest = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final targetResponse =
        ReadyAndValidInterface<Frame<Logic>>(Frame(Logic(width: 8)));
    final responses = List.generate(
        2, (_) => ReadyAndValidInterface<Frame<Logic>>(Frame(Logic(width: 8))));
    final router = ReadyValidRequestResponseRouter<Logic, Frame<Logic>>(
      clk: clk,
      reset: reset,
      upstreamRequests: requests,
      downstreamRequests: targetRequest,
      downstreamResponses: targetResponse,
      upstreamResponses: responses,
      maximumOutstanding: 1,
      responseCompletionName: 'lastBeat',
      responseCompletion: (response) => response.last,
    );
    await router.build();
    unawaited(Simulator.run());

    reset.inject(1);
    targetRequest.ready.inject(1);
    targetResponse.valid.inject(0);
    for (final request in requests) {
      request.valid.inject(0);
    }
    for (final response in responses) {
      response.ready.inject(1);
    }
    await clk.nextPosedge;
    reset.inject(0);

    requests[0]
      ..valid.inject(1)
      ..data.inject(0x10);
    await clk.nextPosedge;
    requests[0].valid.inject(0);
    requests[1]
      ..valid.inject(1)
      ..data.inject(0x20);
    targetResponse
      ..valid.inject(1)
      ..data.data.inject(0xa0)
      ..data.last.inject(1);
    await clk.nextNegedge;
    expect(requests[1].ready.value, LogicValue.one);
    await clk.nextPosedge;
    requests[1].valid.inject(0);
    targetResponse.valid.inject(0);
    expect(router.outstanding.value.toInt(), 1);
    await Simulator.endSimulation();
  });
}
