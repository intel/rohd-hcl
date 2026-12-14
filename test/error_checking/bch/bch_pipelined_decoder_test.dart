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
    final decoder = ReadyValidBchSingleErrorPipelinedDecoder(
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

  for (final kind in ['single', 'two', 'general']) {
    for (final retained in [false, true]) {
      test('$kind core ${retained ? "retains" : "schedules"} typed results',
          () async {
        final code = BchCode(
          field: BinaryExtensionField(
            modulus: BinaryPolynomial.fromBinary('10011'),
          ),
          designedDistance: 5,
          shortening: 3,
        );
        final clk = SimpleClockGenerator(10).clk;
        final reset = Logic()..put(1);
        final accept = Logic()..put(0);
        final consume = Logic()..put(0);
        final frame = CodecFrame(Logic(width: code.length));
        final schema = CodecFrame(_Message());
        final consumeResult = retained
            ? StaticOrRuntimeParameter.runtime(consume, name: 'consumeResult')
            : null;
        final CodecEngine<Logic, _Message> decoder;
        final CodecDecodeStatus status;
        switch (kind) {
          case 'single':
            final core = BchSingleErrorPipelinedDecoder(
              clk: clk,
              reset: reset,
              code: code,
              accept: accept,
              inputFrame: frame,
              resultSchema: schema,
              consumeResult: consumeResult,
              pipelineDepth: 3,
            );
            decoder = core;
            status = core.status;
          case 'two':
            final core = BchTwoErrorPipelinedDecoder(
              clk: clk,
              reset: reset,
              code: code,
              accept: accept,
              inputFrame: frame,
              resultSchema: schema,
              consumeResult: consumeResult,
            );
            decoder = core;
            status = core.status;
          case 'general':
            final core = BchGeneralPipelinedDecoder(
              clk: clk,
              reset: reset,
              code: code,
              accept: accept,
              inputFrame: frame,
              resultSchema: schema,
              consumeResult: consumeResult,
              correctionCapacity: 2,
            );
            decoder = core;
            status = core.status;
          default:
            fail('Unknown decoder kind: $kind');
        }
        await decoder.build();
        expect(decoder.inputs.containsKey('consumeResult'), retained);
        unawaited(Simulator.run());
        await clk.nextPosedge;
        reset.inject(0);
        final message = BigInt.from(0xb);
        final errors = kind == 'single'
            ? BigInt.one << 3
            : (BigInt.one << 3) | (BigInt.one << 5);
        frame.data.inject(code.encode(message) ^ errors);
        frame.start.inject(1);
        frame.last.inject(1);
        accept.inject(1);
        await clk.nextPosedge;
        accept.inject(0);
        await clk.nextPosedge;
        await clk.nextPosedge;
        expect(decoder.resultValid.value, LogicValue.one);
        expect(decoder.result.data.low.value.toInt(), 3);
        expect(decoder.result.data.high.value.toInt(), 2);
        expect(status.corrected.value, LogicValue.one);
        expect(status.frameDone.value, LogicValue.one);
        expect(status.iterationCount.value.toInt(), 3);
        expect(decoder.result.start.value, LogicValue.one);
        expect(decoder.result.last.value, LogicValue.one);
        final keptStatus = status.value;
        await clk.nextPosedge;
        expect(decoder.resultValid.value,
            retained ? LogicValue.one : LogicValue.zero);
        if (retained) {
          expect(status.value, keptStatus);
          expect(decoder.result.data.value.toBigInt(), message);
          consume.inject(1);
          await clk.nextPosedge;
          expect(decoder.resultValid.value, LogicValue.zero);
        }
        accept.inject(1);
        await clk.nextPosedge;
        accept.inject(0);
        reset.inject(1);
        await clk.nextPosedge;
        reset.inject(0);
        for (var cycle = 0; cycle < 3; cycle++) {
          await clk.nextPosedge;
          expect(decoder.resultValid.value, LogicValue.zero);
        }
        expect(decoder.canAccept.value, LogicValue.one);
        await Simulator.endSimulation();
      });
    }
  }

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
    final decoder = ReadyValidBchSingleErrorPipelinedDecoder(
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
