// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_response_retirement_test.dart
// Tests completion-aware keyed response retirement.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Response extends LogicStructure {
  Logic get key => elements[0];
  Logic get data => elements[1];
  Logic get last => elements[2];

  _Response()
      : super([
          Logic(name: 'key', width: 2),
          Logic(name: 'data', width: 8),
          Logic(name: 'last'),
        ], name: 'response');

  _Response._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _Response clone({String? name}) => _Response._clone(this, name: name);
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('retires multi-beat responses in accepted request order', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requestValid = Logic();
    final requestKey = Logic(width: 2);
    final upstream = ReadyValidInterface<_Response>(_Response(),
        contract: ReadyValidContract.validThenReady);
    final downstream = ReadyValidInterface<_Response>(_Response(),
        contract: ReadyValidContract.readyAndValid);
    final gate = ReadyValidResponseRetirementGate<_Response>(
        clk: clk,
        reset: reset,
        requestValid: requestValid,
        requestKey: requestKey,
        upstream: upstream,
        downstream: downstream,
        depth: 2,
        responseKey: (response) => response.key,
        responseCompletion: (response) => response.last);
    await gate.build();
    unawaited(Simulator.run());

    reset.inject(1);
    requestValid.inject(0);
    upstream.valid.inject(0);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    reset.inject(0);

    for (final key in [1, 2]) {
      requestKey.inject(key);
      requestValid.inject(1);
      await clk.nextPosedge;
    }
    requestValid.inject(0);

    // A response for the later key is held until the earlier request retires.
    upstream.data.key.inject(2);
    upstream.data.data.inject(0x20);
    upstream.data.last.inject(1);
    upstream.valid.inject(1);
    await clk.nextNegedge;
    expect(downstream.valid.value, LogicValue.zero);
    expect(upstream.ready.value, LogicValue.zero);

    // Key 1 remains selected through its non-final beat.
    upstream.data.key.inject(1);
    upstream.data.data.inject(0x10);
    upstream.data.last.inject(0);
    await clk.nextPosedge;
    expect(gate.headKey.value, LogicValue.ofInt(1, 2));
    upstream.data.data.inject(0x11);
    upstream.data.last.inject(1);
    await clk.nextPosedge;
    expect(gate.headKey.value, LogicValue.ofInt(2, 2));

    // The previously blocked key can now retire.
    upstream.data.key.inject(2);
    upstream.data.data.inject(0x20);
    upstream.data.last.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(gate.empty.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('reuses a full request-token queue on final response acceptance',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requestValid = Logic();
    final requestKey = Logic(width: 2);
    final upstream = ReadyValidInterface<_Response>(_Response(),
        contract: ReadyValidContract.validThenReady);
    final downstream = ReadyValidInterface<_Response>(_Response(),
        contract: ReadyValidContract.readyAndValid);
    final gate = ReadyValidResponseRetirementGate<_Response>(
      clk: clk,
      reset: reset,
      requestValid: requestValid,
      requestKey: requestKey,
      upstream: upstream,
      downstream: downstream,
      depth: 1,
      responseKey: (response) => response.key,
      responseCompletion: (response) => response.last,
    );
    await gate.build();
    unawaited(Simulator.run());

    reset.inject(1);
    requestValid.inject(0);
    upstream.valid.inject(0);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    reset.inject(0);

    requestKey.inject(1);
    requestValid.inject(1);
    await clk.nextPosedge;
    requestKey.inject(2);
    upstream.data
      ..key.inject(1)
      ..data.inject(0x10)
      ..last.inject(1);
    upstream.valid.inject(1);
    await clk.nextNegedge;
    expect(gate.requestReady.value, LogicValue.one);
    await clk.nextPosedge;
    requestValid.inject(0);
    upstream.data.key.inject(2);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(gate.empty.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('buffers an early response until its request reaches retirement',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requestValid = Logic();
    final requestKey = Logic(width: 2);
    final upstream = ReadyValidInterface<_Response>(_Response(),
        contract: ReadyValidContract.validThenReady);
    final downstream = ReadyValidInterface<_Response>(_Response(),
        contract: ReadyValidContract.readyAndValid);
    final reorder = ReadyValidBufferedResponseRetirement<_Response>(
        clk: clk,
        reset: reset,
        requestValid: requestValid,
        requestKey: requestKey,
        upstream: upstream,
        downstream: downstream,
        keyCount: 4,
        requestDepth: 2,
        responseDepthPerKey: 2,
        responseKey: (response) => response.key,
        responseCompletion: (response) => response.last);
    await reorder.build();
    unawaited(Simulator.run());

    reset.inject(1);
    requestValid.inject(0);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    for (final key in [1, 2]) {
      requestKey.inject(key);
      requestValid.inject(1);
      await clk.nextPosedge;
    }
    requestValid.inject(0);

    // Key 2 is accepted immediately, then retained while key 1 is oldest.
    upstream.data.key.inject(2);
    upstream.data.data.inject(0x20);
    upstream.data.last.inject(1);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    expect(upstream.ready.previousValue, LogicValue.one);
    expect(downstream.valid.value, LogicValue.zero);

    upstream.data.key.inject(1);
    upstream.data.data.inject(0x10);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.valid.previousValue, LogicValue.one);
    expect(downstream.data.key.previousValue, LogicValue.ofInt(1, 2));

    await clk.nextNegedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.key.value, LogicValue.ofInt(2, 2));
    await clk.nextPosedge;
    expect(downstream.valid.previousValue, LogicValue.one);
    expect(downstream.data.key.previousValue, LogicValue.ofInt(2, 2));
    expect(reorder.empty.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('captures a replacement while a full head-key response FIFO retires',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final requestValid = Logic();
    final requestKey = Logic(width: 2);
    final upstream = ReadyValidInterface<_Response>(_Response(),
        contract: ReadyValidContract.validThenReady);
    final downstream = ReadyValidInterface<_Response>(_Response(),
        contract: ReadyValidContract.readyAndValid);
    final reorder = ReadyValidBufferedResponseRetirement<_Response>(
        clk: clk,
        reset: reset,
        requestValid: requestValid,
        requestKey: requestKey,
        upstream: upstream,
        downstream: downstream,
        keyCount: 2,
        requestDepth: 2,
        responseDepthPerKey: 1,
        responseKey: (response) => response.key,
        responseCompletion: (response) => response.last);
    await reorder.build();
    unawaited(Simulator.run());

    reset.inject(1);
    requestValid.inject(0);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    // Request order is key zero then key one. Fill key one's one-entry FIFO
    // early; retirement must remain blocked on key zero.
    for (final key in [0, 1]) {
      requestKey.inject(key);
      requestValid.inject(1);
      await clk.nextPosedge;
    }
    requestValid.inject(0);
    upstream.data
      ..key.inject(1)
      ..data.inject(0x20)
      ..last.inject(1);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);

    // Capture the earlier key's terminal response, then retire it so key one
    // becomes the head with its FIFO still full.
    upstream.data
      ..key.inject(0)
      ..data.inject(0x10)
      ..last.inject(1);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.data.data.previousValue, LogicValue.ofInt(0x10, 8));

    // The existing key-one beat retires while another key-one beat arrives.
    // A full FIFO may accept this replacement on the same edge, preserving
    // both beats in order rather than backpressuring or dropping the second.
    upstream.data
      ..key.inject(1)
      ..data.inject(0x21)
      ..last.inject(1);
    upstream.valid.inject(1);
    await clk.nextNegedge;
    expect(upstream.ready.value, LogicValue.one);
    expect(downstream.data.data.value, LogicValue.ofInt(0x20, 8));
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(downstream.data.data.value, LogicValue.ofInt(0x21, 8));
    await clk.nextPosedge;
    expect(reorder.empty.value, LogicValue.one);
    await Simulator.endSimulation();
  });
}
