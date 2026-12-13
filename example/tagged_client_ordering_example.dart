// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_client_ordering_example.dart
// Returns variable-latency replies in order within each client, not globally.
//
// 2026 December 3
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

const _clientCount = 2;
const _callerId = 3;
const _callerIdWidth = 2;
const _depthPerClient = 2;
const _localTagWidth = 1;
const _workerTagWidth = 1 + _localTagWidth;

Tagged<Logic> _word(int tagWidth) =>
    Tagged(Logic(name: 'word', width: 8), tagWidth: tagWidth);

class _ClientOrderedService extends Module {
  _ClientOrderedService({
    required Logic clk,
    required Logic reset,
    required List<ReadyValidInterface<Tagged<Logic>>> requests,
    required List<ReadyValidInterface<Tagged<Logic>>> responses,
    required ReadyValidInterface<Tagged<Logic>> workerRequests,
    required ReadyValidInterface<Tagged<Logic>> workerResponses,
  }) {
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final toWorker = addPairInterface(workerRequests, PairRole.provider,
        uniquify: (original) => 'to_worker_$original');
    final fromWorker = addPairInterface(workerResponses, PairRole.consumer,
        uniquify: (original) => 'from_worker_$original');
    final issued = [
      for (var client = 0; client < _clientCount; client++)
        ValidThenReadyInterface(_word(_workerTagWidth)),
    ];
    final returned = [
      for (var client = 0; client < _clientCount; client++)
        ValidThenReadyInterface(_word(_workerTagWidth)),
    ];
    ReadyValidRoundRobinMux(
        clk: localClk,
        reset: localReset,
        upstreams: issued,
        downstream: toWorker);
    ReadyValidDemux(
        upstream: fromWorker,
        downstreams: returned,
        select: fromWorker.data.tag[_localTagWidth]);

    for (var client = 0; client < _clientCount; client++) {
      final request = addPairInterface(requests[client], PairRole.consumer,
          uniquify: (original) => 'client_${client}_request_$original');
      final response = addPairInterface(responses[client], PairRole.provider,
          uniquify: (original) => 'client_${client}_response_$original');
      final mappedRequest = ValidThenReadyInterface(_word(_localTagWidth));
      final rawReply = ValidThenReadyInterface(_word(_localTagWidth));
      final orderedReply =
          IrrevocableReadyValidInterface(_word(_localTagWidth));
      ReadyValidTagTranslator(
          clk: localClk,
          reset: localReset,
          upstreamRequests: request,
          downstreamRequests: mappedRequest,
          downstreamResponses: orderedReply,
          upstreamResponses: response,
          maxInFlight: _depthPerClient,
          name: 'client_${client}_tags');

      final toService = issued[client];
      final fromService = returned[client];
      final order = ReadyValidBufferedResponseRetirement(
          clk: localClk,
          reset: localReset,
          requestValid: mappedRequest.valid & toService.ready,
          requestKey: mappedRequest.data.tag,
          upstream: rawReply,
          downstream: orderedReply,
          keyCount: _depthPerClient,
          requestDepth: _depthPerClient,
          responseDepthPerKey: 1,
          responseKey: (reply) => reply.tag,
          name: 'client_${client}_order');

      // Record the order token only on the edge that launches the request.
      mappedRequest.ready <= order.requestReady & toService.ready;
      toService.valid <= mappedRequest.valid & order.requestReady;
      toService.data.tag <=
          [Const(client, width: 1), mappedRequest.data.tag].concat();
      toService.data.data <= mappedRequest.data.data;
      fromService.ready <= rawReply.ready;
      rawReply.valid <= fromService.valid;
      rawReply.data.tag <= fromService.data.tag.getRange(0, _localTagWidth);
      rawReply.data.data <= fromService.data.data;
    }
  }
}

/// Simulates two clients that both use ID 3, including a stalled reply sink.
Future<void> main({bool noPrint = false}) async {
  await Simulator.reset();
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final requests = [
    for (var client = 0; client < _clientCount; client++)
      IrrevocableReadyValidInterface(_word(_callerIdWidth)),
  ];
  final responses = [
    for (var client = 0; client < _clientCount; client++)
      IrrevocableReadyValidInterface(_word(_callerIdWidth)),
  ];
  final workerRequests = ValidThenReadyInterface(_word(_workerTagWidth));
  final workerResponses =
      IrrevocableReadyValidInterface(_word(_workerTagWidth));
  final service = _ClientOrderedService(
      clk: clk,
      reset: reset,
      requests: requests,
      responses: responses,
      workerRequests: workerRequests,
      workerResponses: workerResponses);
  await service.build();
  unawaited(Simulator.run());

  bool transferred(ReadyValidInterface<Tagged<Logic>> stream) =>
      stream.valid.previousValue == LogicValue.one &&
      stream.ready.previousValue == LogicValue.one;

  Future<int> issue(int client, int payload) async {
    final request = requests[client];
    request.data.tag.inject(_callerId);
    request.data.data.inject(payload);
    request.valid.inject(1);
    await clk.nextPosedge;
    if (!transferred(request) ||
        !transferred(workerRequests) ||
        workerRequests.data.data.previousValue?.toInt() != payload) {
      throw StateError(
          'Worker did not accept the request from client $client.');
    }
    request.valid.inject(0);
    return workerRequests.data.tag.previousValue!.toInt();
  }

  Future<void> reply(int tag, int payload) async {
    workerResponses.data.tag.inject(tag);
    workerResponses.data.data.inject(payload);
    workerResponses.valid.inject(1);
    await clk.nextPosedge;
    if (!transferred(workerResponses)) {
      throw StateError('Shared service could not accept reply for tag $tag.');
    }
    workerResponses.valid.inject(0);
  }

  void checkReply(int client, int payload) {
    final response = responses[client];
    if (!transferred(response) ||
        response.data.tag.previousValue?.toInt() != _callerId ||
        response.data.data.previousValue?.toInt() != payload) {
      throw StateError(
          'Unexpected reply at client $client: expected $payload.');
    }
  }

  try {
    reset.inject(1);
    for (final request in requests) {
      request.valid.inject(0);
    }
    responses[0].ready.inject(0);
    responses[1].ready.inject(1);
    workerRequests.ready.inject(1);
    workerResponses.valid.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    final a0 = await issue(0, 0x10);
    final a1 = await issue(0, 0x11);
    final b0 = await issue(1, 0x20);
    if ({a0, a1, b0}.length != 3) {
      throw StateError('Concurrent requests must have distinct worker tags.');
    }
    await reply(a1, 0xa1);
    if (responses[0].valid.value != LogicValue.zero) {
      throw StateError('Client A offered its second reply before its first.');
    }
    await reply(a0, 0xa0);
    await reply(b0, 0xb0);
    await clk.nextPosedge;
    checkReply(1, 0xb0);
    if (responses[0].valid.value != LogicValue.one ||
        responses[0].data.data.value.toInt() != 0xa0 ||
        transferred(responses[0])) {
      throw StateError(
          'Client A did not hold its first reply during the stall.');
    }
    responses[0].ready.inject(1);
    await clk.nextPosedge;
    checkReply(0, 0xa0);
    await clk.nextPosedge;
    checkReply(0, 0xa1);
    if (!noPrint) {
      stdout.writeln('Replies accepted: B0, A0, A1 (all with caller ID 3).');
    }
  } finally {
    await Simulator.endSimulation();
  }
}
