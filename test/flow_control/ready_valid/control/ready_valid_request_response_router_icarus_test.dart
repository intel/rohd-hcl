// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_request_response_router_icarus_test.dart
// Exercises shared ordered targets and independent response backpressure.
//
// 2026 December 9
// Author: Desmond A. Kirkpatrick and Copilot

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/test/icarus_test_utils.dart'
    show checkPackedIcarusVectors;
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test(
    'shares a queued target without returning replies to the wrong client',
    () async {
      final fixture = _SharedTarget();
      await fixture.build();
      final vectors = <Vector>[];

      void cycle(
        Map<String, int> inputs, {
        Map<String, int> before = const {},
        Map<String, int> after = const {},
      }) {
        vectors
          ..add(Vector({'clk': 0, ...inputs}, before))
          ..add(Vector({'clk': 1}, after));
      }

      cycle(
        {
          'reset': 1,
          'request0Valid': 1,
          'request0Data': 0x10,
          'request1Valid': 1,
          'request1Data': 0x20,
          'response0Ready': 0,
          'response1Ready': 1,
        },
        after: {'outstanding': 0, 'request0Ready': 0, 'request1Ready': 0},
      );
      cycle(
        {'reset': 0},
        before: {'request0Ready': 1, 'request1Ready': 0},
        after: {'outstanding': 1, 'response0Valid': 1, 'response0Data': 0x11},
      );
      cycle(
        {'request0Valid': 0},
        before: {'request1Ready': 1, 'response1Valid': 0},
        after: {'outstanding': 2, 'response0Data': 0x11},
      );
      cycle(
        {'request1Valid': 0},
        before: {
          'response0Valid': 1,
          'response0Data': 0x11,
          'response1Valid': 0,
        },
        after: {'outstanding': 2, 'response0Data': 0x11},
      );

      cycle(
        {'response0Ready': 1},
        before: {'response0Valid': 1, 'response0Data': 0x11},
        after: {'outstanding': 1, 'response1Valid': 1, 'response1Data': 0x21},
      );
      cycle(
        {},
        before: {'response1Valid': 1, 'response1Data': 0x21},
        after: {'outstanding': 0, 'response0Valid': 0, 'response1Valid': 0},
      );

      cycle(
        {'request0Valid': 1, 'request0Data': 0x30, 'response0Ready': 0},
        after: {'outstanding': 1, 'response0Data': 0x31},
      );
      cycle(
        {'reset': 1, 'response0Ready': 1},
        before: {'request0Ready': 0, 'response0Valid': 0},
        after: {'outstanding': 0, 'response0Valid': 0},
      );
      cycle(
        {
          'reset': 0,
          'request0Valid': 0,
          'request1Valid': 1,
          'request1Data': 0x40,
        },
        after: {'outstanding': 1, 'response1Valid': 1, 'response1Data': 0x41},
      );
      cycle(
        {'request1Valid': 0},
        before: {'response1Valid': 1, 'response1Data': 0x41},
        after: {'outstanding': 0, 'response1Valid': 0},
      );

      await SimCompare.checkFunctionalVector(fixture, vectors);
      await checkPackedIcarusVectors(fixture, vectors);
    },
  );

  test(
    'retains framed owners and replaces a full slot on completion',
    () async {
      final fixture = _FramedRouter();
      await fixture.build();
      final vectors = <Vector>[];

      void cycle(
        Map<String, int> inputs, {
        Map<String, int> before = const {},
        Map<String, int> after = const {},
      }) {
        vectors
          ..add(Vector({'clk': 0, ...inputs}, before))
          ..add(Vector({'clk': 1}, after));
      }

      cycle(
        {
          'reset': 1,
          'request0Valid': 0,
          'request0Data': 0x10,
          'request1Valid': 0,
          'request1Data': 0x20,
          'targetRequestReady': 1,
          'targetResponseValid': 0,
          'targetResponseData': 0,
          'targetResponseLast': 0,
          'response0Ready': 0,
          'response1Ready': 0,
        },
        after: {'outstanding': 0},
      );
      cycle(
        {'reset': 0, 'request0Valid': 1},
        before: {'request0Ready': 1, 'targetRequestData': 0x10},
        after: {'outstanding': 1},
      );
      cycle(
        {
          'request0Valid': 0,
          'request1Valid': 1,
          'targetResponseValid': 1,
          'targetResponseData': 0xa0,
        },
        before: {
          'request1Ready': 0,
          'targetRequestValid': 0,
          'targetResponseReady': 0,
          'response0Valid': 1,
          'response0Data': 0xa0,
          'response0Last': 0,
          'response1Valid': 0,
        },
        after: {'outstanding': 1},
      );
      cycle(
        {'response0Ready': 1},
        before: {'request1Ready': 0, 'targetResponseReady': 1},
        after: {'outstanding': 1},
      );
      cycle(
        {
          'response0Ready': 0,
          'targetResponseData': 0xa1,
          'targetResponseLast': 1,
        },
        before: {
          'request1Ready': 0,
          'targetResponseReady': 0,
          'response0Valid': 1,
          'response0Data': 0xa1,
          'response0Last': 1,
          'response1Valid': 0,
        },
        after: {'outstanding': 1},
      );
      cycle(
        {'response0Ready': 1},
        before: {
          'request1Ready': 1,
          'targetRequestValid': 1,
          'targetRequestData': 0x20,
          'targetResponseReady': 1,
          'response0Valid': 1,
          'response0Data': 0xa1,
          'response1Valid': 0,
        },
        after: {'outstanding': 1},
      );
      cycle(
        {'request1Valid': 0, 'targetResponseData': 0xb0},
        before: {
          'targetResponseReady': 0,
          'response0Valid': 0,
          'response1Valid': 1,
          'response1Data': 0xb0,
          'response1Last': 1,
        },
        after: {'outstanding': 1},
      );
      cycle(
        {'response1Ready': 1},
        before: {'targetResponseReady': 1, 'response1Valid': 1},
        after: {'outstanding': 0},
      );
      cycle(
        {'targetResponseData': 0xee},
        before: {
          'targetResponseReady': 1,
          'response0Valid': 0,
          'response1Valid': 0,
          'invalidResponse': 1,
        },
        after: {'outstanding': 0},
      );

      await SimCompare.checkFunctionalVector(fixture, vectors);
      await checkPackedIcarusVectors(fixture, vectors);
    },
  );

  test('routes action-driven clients to a ready/valid target', () async {
    final fixture = _ActionAndReadyValidRouter();
    await fixture.build();
    final vectors = <Vector>[];

    void cycle(
      Map<String, int> inputs, {
      Map<String, int> before = const {},
      Map<String, int> after = const {},
    }) {
      vectors
        ..add(Vector({'clk': 0, ...inputs}, before))
        ..add(Vector({'clk': 1}, after));
    }

    cycle({
      'reset': 1,
      'offer0': 0,
      'offer1': 0,
      'data0': 0x10,
      'data1': 0x20,
      'targetReady': 0,
      'responseOffer': 0,
      'responseData': 0,
      'responseLast': 0,
      'consume0': 0,
      'consume1': 0,
    }, after: {
      'outstanding': 0
    });
    cycle(
      {'reset': 0, 'offer0': 1, 'offer1': 1},
      before: {
        'targetValid': 1,
        'targetData': 0x10,
        'accepted': 0,
      },
      after: {'outstanding': 0},
    );
    cycle(
      {'targetReady': 1},
      before: {'accepted': 1, 'targetData': 0x10},
      after: {'outstanding': 1},
    );
    cycle(
      {
        'offer0': 0,
        'responseOffer': 1,
        'responseData': 0xa0,
        'consume0': 1,
      },
      before: {
        'targetValid': 0,
        'accepted': 0,
        'responseAvailable': 1,
        'routedData': 0xa0,
        'responseCanAccept': 1,
      },
      after: {'outstanding': 1},
    );
    cycle(
      {'responseData': 0xa1, 'responseLast': 1},
      before: {
        'accepted': 2,
        'targetValid': 1,
        'targetData': 0x20,
        'responseAvailable': 1,
        'routedData': 0xa1,
      },
      after: {'outstanding': 1},
    );
    cycle(
      {
        'offer1': 0,
        'responseData': 0xb0,
        'consume0': 0,
      },
      before: {
        'responseAvailable': 2,
        'responseCanAccept': 0,
        'routedData': 0xb0,
      },
      after: {'outstanding': 1},
    );
    cycle(
      {'consume1': 1},
      before: {'responseAvailable': 2, 'responseCanAccept': 1},
      after: {'outstanding': 0},
    );

    await SimCompare.checkFunctionalVector(fixture, vectors);
    await checkPackedIcarusVectors(fixture, vectors);
  });
}

class _SharedTarget extends Module {
  _SharedTarget() : super(definitionName: 'SharedOrderedTarget') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final requests = [
      for (var client = 0; client < 2; client++)
        ReadyAndValidInterface(
          addInput('request${client}Data', Logic(width: 8), width: 8),
        )..valid.gets(addInput('request${client}Valid', Logic())),
    ];
    final responses = [
      for (var client = 0; client < 2; client++)
        ValidThenReadyInterface(Logic(width: 8, name: 'reply')),
    ];
    for (final (client, response) in responses.indexed) {
      response.ready <=
          response.valid & addInput('response${client}Ready', Logic());
    }
    final targetRequest = ReadyAndValidInterface(
      Logic(width: 8, name: 'request'),
    );
    final targetResult = ReadyAndValidInterface(
      Logic(width: 8, name: 'result'),
    );
    final targetResponse = IrrevocableReadyValidInterface(
      Logic(width: 8, name: 'result'),
    );
    targetRequest.ready <= targetResult.ready;
    targetResult.valid <= targetRequest.valid;
    targetResult.data <= targetRequest.data + 1;
    ReadyValidRegisterSlice(
      clk: clk,
      reset: reset,
      upstream: targetResult,
      downstream: targetResponse,
      name: 'target_response_storage',
    );
    final router = ReadyValidRequestResponseRouter(
      clk: clk,
      reset: reset,
      upstreamRequests: requests,
      downstreamRequests: targetRequest,
      downstreamResponses: targetResponse,
      upstreamResponses: responses,
      maximumOutstanding: 2,
    );
    addOutput('outstanding', width: router.outstanding.width) <=
        router.outstanding;
    for (var client = 0; client < 2; client++) {
      addOutput('request${client}Ready') <= requests[client].ready;
      addOutput('response${client}Valid') <= responses[client].valid;
      addOutput('response${client}Data', width: 8) <= responses[client].data;
    }
  }
}

class _FramedRouter extends Module {
  _FramedRouter() : super(definitionName: 'FramedOrderedRouter') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final requests = [
      for (var client = 0; client < 2; client++)
        ReadyAndValidInterface(
          addInput('request${client}Data', Logic(width: 8), width: 8),
        )..valid.gets(addInput('request${client}Valid', Logic())),
    ];
    final targetRequest = ReadyAndValidInterface(Logic(width: 8))
      ..ready.gets(addInput('targetRequestReady', Logic()));
    final targetResponse = ReadyAndValidInterface(Frame(Logic(width: 8)))
      ..valid.gets(addInput('targetResponseValid', Logic()));
    targetResponse.data.data <=
        addInput('targetResponseData', Logic(width: 8), width: 8);
    targetResponse.data.last <= addInput('targetResponseLast', Logic());
    final responses = [
      for (var client = 0; client < 2; client++)
        ReadyAndValidInterface(Frame(Logic(width: 8)))
          ..ready.gets(addInput('response${client}Ready', Logic())),
    ];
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
    addOutput('outstanding', width: router.outstanding.width) <=
        router.outstanding;
    addOutput('invalidResponse') <= router.invalidResponse;
    addOutput('targetRequestValid') <= targetRequest.valid;
    addOutput('targetRequestData', width: 8) <= targetRequest.data;
    addOutput('targetResponseReady') <= targetResponse.ready;
    for (var client = 0; client < 2; client++) {
      addOutput('request${client}Ready') <= requests[client].ready;
      addOutput('response${client}Valid') <= responses[client].valid;
      addOutput('response${client}Data', width: 8) <=
          responses[client].data.data;
      addOutput('response${client}Last') <= responses[client].data.last;
    }
  }
}

class _ActionAndReadyValidRouter extends Module {
  _ActionAndReadyValidRouter()
      : super(definitionName: 'ActionAndReadyValidRouter') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final offers = [
      for (var index = 0; index < 2; index++) addInput('offer$index', Logic()),
    ];
    final payloads = [
      for (var index = 0; index < 2; index++)
        addInput('data$index', Logic(width: 8), width: 8),
    ];
    final response = Frame(Logic(width: 8));
    response.data <= addInput('responseData', Logic(width: 8), width: 8);
    response.last <= addInput('responseLast', Logic());
    final service = Logic();
    final router = RequestResponseRouter<Logic, Frame<Logic>>(
      clk: clk,
      reset: reset,
      requestOffers: offers,
      requestPayloads: payloads,
      requestService: service,
      responseOffer: addInput('responseOffer', Logic()),
      responsePayload: response,
      responseComplete: response.last,
      responseServices: [
        for (var index = 0; index < 2; index++)
          addInput('consume$index', Logic()),
      ],
      maximumOutstanding: 1,
    );
    final target = ReadyAndValidInterface(Logic(width: 8))
      ..ready.gets(addInput('targetReady', Logic()));
    ReadyValidEgressAttachmentPolicy<Logic>(
      requiresRetention: false,
      coreGatesTransfer: true,
    ).attach(
      downstream: target,
      offerValid: router.requestAvailable,
      payload: router.requestData,
      transfer: service,
    );
    addOutput('targetValid') <= target.valid;
    addOutput('targetData', width: 8) <= target.data;
    addOutput('accepted', width: 2) <= router.requestAccepted;
    addOutput('responseAvailable', width: 2) <= router.responseAvailable;
    addOutput('responseCanAccept') <= router.responseCanAccept;
    addOutput('routedData', width: 8) <= router.responseData.data;
    addOutput('outstanding', width: router.outstanding.width) <=
        router.outstanding;
  }
}
