// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_pipelined_decoder_test.dart
// Tests for Bch Pipelined Decoder.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('pipelines BCH correction and holds output under backpressure',
      () async {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidCodecInterface(Logic(width: code.length));
    final downstream = ReadyValidCodecInterface(Logic(width: code.messageBits));
    final decoder = BchPipelinedDecoder(
      clk: clk,
      reset: reset,
      code: code,
      upstream: upstream,
      downstream: downstream,
      pipelineDepth: 3,
    );
    await decoder.build();
    unawaited(Simulator.run());

    final message = BigInt.from(0x53);
    final received = code.encode(message) ^ (BigInt.one << 3);
    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.data.data.inject(received);
    upstream.data.start.inject(1);
    upstream.data.last.inject(1);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    await clk.nextPosedge;
    await clk.nextPosedge;

    expect(decoder.downstream.valid.value.toInt(), equals(1));
    expect(decoder.downstream.data.data.value.toBigInt(), equals(message));
    expect(decoder.status.corrected.value.toInt(), equals(1));
    expect(decoder.status.frameDone.value.toInt(), equals(1));
    expect(decoder.status.iterationCount.value.toInt(), equals(3));

    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(decoder.downstream.valid.value.toInt(), equals(0));
    await Simulator.endSimulation();
  });

  test('corrects a shortened codeword into a typed held response', () async {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
      shortening: 3,
    );
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic()..put(1);
    final input = ReadyValidCodecInterface(Logic(width: code.length))
      ..valid.put(0);
    final output = ReadyValidCodecInterface(_Message())..ready.put(0);
    final decoder = BchPipelinedDecoder(
      clk: clk,
      reset: reset,
      code: code,
      upstream: input,
      downstream: output,
    );
    await decoder.build();
    unawaited(Simulator.run());
    await clk.nextPosedge;
    reset.inject(0);
    input.data.data.inject(
        code.encode(BigInt.from(0xb)) ^ (BigInt.one << (code.length - 1)));
    input.data.start.inject(1);
    input.data.last.inject(1);
    input.valid.inject(1);
    await clk.nextPosedge;
    input.valid.inject(0);
    await clk.nextPosedge;
    await clk.nextPosedge;

    expect(output.valid.value, LogicValue.one);
    expect(decoder.downstream.data.data.low.value.toInt(), 3);
    expect(decoder.downstream.data.data.high.value.toInt(), 2);
    expect(decoder.status.corrected.value, LogicValue.one);
    expect(decoder.status.frameDone.value, LogicValue.one);
    output.ready.inject(1);
    await clk.nextPosedge;
    expect(output.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });
}

class _Message extends LogicStructure {
  Logic get low => elements[0];
  Logic get high => elements[1];

  _Message({String name = 'message'})
      : super([Logic(name: 'low', width: 2), Logic(name: 'high', width: 2)],
            name: name);

  @override
  _Message clone({String? name}) => _Message(name: name ?? this.name);
}
