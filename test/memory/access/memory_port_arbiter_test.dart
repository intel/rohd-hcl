// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_port_arbiter_test.dart
// Tests bounded 1R1W synchronous-memory port arbitration.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('arbitrates reads and returns each response to its issuing client',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final readRequests = List.generate(
        2, (index) => ReadyAndValidInterface<Logic>(Logic(width: 2)));
    final readResponses = List.generate(
        2, (index) => ReadyAndValidInterface<Logic>(Logic(width: 8)));
    final writeRequest = ReadyAndValidInterface<MemoryWriteRequest>(
        MemoryWriteRequest(dataWidth: 8, addrWidth: 2));
    final arbiter = ReadyValidMemoryPortArbiter(
        clk: clk,
        reset: reset,
        readRequests: readRequests,
        readResponses: readResponses,
        writeRequests: [writeRequest],
        depth: 4,
        memoryFunctor: synchronousRegisterFileFunctor,
        maximumOutstandingReads: 2);
    await arbiter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    for (final request in readRequests) {
      request.valid.inject(0);
    }
    for (final response in readResponses) {
      response.ready.inject(0);
    }
    writeRequest.valid.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    writeRequest.valid.inject(1);
    writeRequest.data.addr.inject(0);
    writeRequest.data.data.inject(0xa0);
    await clk.nextPosedge;
    writeRequest.data.addr.inject(1);
    writeRequest.data.data.inject(0xb1);
    await clk.nextPosedge;
    writeRequest.valid.inject(0);

    // Fixed priority admits client zero first, then client one.
    readRequests[0].valid.inject(1);
    readRequests[0].data.inject(0);
    readRequests[1].valid.inject(1);
    readRequests[1].data.inject(1);
    await clk.nextPosedge;
    expect(readRequests[0].ready.previousValue, LogicValue.one);
    expect(readRequests[1].ready.previousValue, LogicValue.zero);

    readRequests[0].valid.inject(0);
    await clk.nextPosedge;
    expect(readRequests[1].ready.previousValue, LogicValue.one);
    readRequests[1].valid.inject(0);

    // Both consumers remain stalled; responses must retain their owners.
    await clk.nextPosedge;
    expect(readResponses[0].valid.value, LogicValue.one);
    expect(readResponses[0].data.value, LogicValue.ofInt(0xa0, 8));
    expect(readResponses[1].valid.value, LogicValue.one);
    expect(readResponses[1].data.value, LogicValue.ofInt(0xb1, 8));
    expect(arbiter.unexpectedResponse.value, LogicValue.zero);
    expect(arbiter.responseOverflow.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('reserves stalled response capacity before issuing another read',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final readRequest = ReadyAndValidInterface<Logic>(Logic(width: 2));
    final readResponse = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final writeRequest = ReadyAndValidInterface<MemoryWriteRequest>(
        MemoryWriteRequest(dataWidth: 8, addrWidth: 2));
    final arbiter = ReadyValidMemoryPortArbiter(
        clk: clk,
        reset: reset,
        readRequests: [readRequest],
        readResponses: [readResponse],
        writeRequests: [writeRequest],
        depth: 4,
        memoryFunctor: synchronousRegisterFileFunctor,
        maximumOutstandingReads: 1);
    await arbiter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    readRequest.valid.inject(0);
    readResponse.ready.inject(0);
    writeRequest.valid.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    // Seed two addresses, then request the first while the response consumer
    // is stalled. The raw response must reserve the only client buffer slot.
    writeRequest.valid.inject(1);
    writeRequest.data.addr.inject(0);
    writeRequest.data.data.inject(0xa0);
    await clk.nextPosedge;
    writeRequest.data.addr.inject(1);
    writeRequest.data.data.inject(0xb1);
    await clk.nextPosedge;
    writeRequest.valid.inject(0);
    readRequest.data.inject(0);
    readRequest.valid.inject(1);
    await clk.nextPosedge;
    readRequest.data.inject(1);
    await clk.nextPosedge;

    expect(readResponse.valid.value, LogicValue.one);
    expect(readResponse.data.value, LogicValue.ofInt(0xa0, 8));
    expect(readRequest.ready.value, LogicValue.zero,
        reason: "The retained response consumes this client's only slot.");
    expect(arbiter.outstandingReads.value, LogicValue.zero);
    expect(arbiter.responseOverflow.value, LogicValue.zero);

    // Draining the first response makes capacity available again. The second
    // request is then admitted and returns the independent second word.
    readResponse.ready.inject(1);
    await clk.nextPosedge;
    await clk.nextPosedge;
    expect(readRequest.ready.previousValue, LogicValue.one);
    readRequest.valid.inject(0);
    await clk.nextPosedge;
    expect(readResponse.valid.value, LogicValue.one);
    expect(readResponse.data.value, LogicValue.ofInt(0xb1, 8));
    expect(arbiter.unexpectedResponse.value, LogicValue.zero);
    expect(arbiter.responseOverflow.value, LogicValue.zero);
    await Simulator.endSimulation();
  });
}
