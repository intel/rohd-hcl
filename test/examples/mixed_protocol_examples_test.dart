// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// mixed_protocol_examples_test.dart
// Tests for mixed protocol examples.
//
// 2026 October 10
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:test/test.dart';

import '../../example/mixed_protocol_fanin_example.dart' as fanin;
import '../../example/mixed_protocol_fanout_example.dart' as fanout;
import '../../example/mixed_protocol_fifo_example.dart' as fifo;

void main() {
  test('mixed protocol examples build and simulate', () async {
    final fifoSummary = await fifo.runMixedProtocolFifoExample(noPrint: true);
    expect(fifoSummary.creditToReadyPayload, 0x11);
    expect(fifoSummary.readyToCreditPayload, 0x22);
    expect(fifoSummary.sourceCreditReturned, isTrue);

    final faninSummary = await fanin.runMixedProtocolFaninExample(
      noPrint: true,
    );
    expect(faninSummary.creditToReadyPayload, 0x30);
    expect(faninSummary.readyToCreditPayload, 0x40);
    expect(faninSummary.returnedSource, 0);

    final fanoutSummary = await fanout.runMixedProtocolFanoutExample(
      noPrint: true,
    );
    expect(fanoutSummary.creditToReadyDeliveries, [1, 1]);
    expect(fanoutSummary.readyToCreditDeliveries, [1, 1]);
  });
}
