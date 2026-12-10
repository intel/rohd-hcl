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
import 'package:test/test.dart';

import '../../../icarus_test_utils.dart';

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
