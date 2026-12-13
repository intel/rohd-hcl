// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_iterative_encoder_test.dart
// Tests for Bch Iterative Encoder.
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

  for (final retained in [false, true]) {
    final behavior = retained ? 'retains' : 'schedules';
    test('neutral iterative encoder $behavior results', () async {
      final code = BchCode(
        field: BinaryExtensionField(
          modulus: BinaryPolynomial.fromBinary('10011'),
        ),
        designedDistance: 5,
      );
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic()..put(1);
      final accept = Logic()..put(0);
      final consume = Logic()..put(0);
      final frame = CodecFrame(Logic(width: code.messageBits));
      final encoder = BchIterativeEncoder(
        clk: clk,
        reset: reset,
        code: code,
        accept: accept,
        inputFrame: frame,
        resultSchema: CodecFrame(Logic(width: code.length)),
        consumeResult: retained
            ? StaticOrRuntimeParameter.runtime(consume, name: 'consumeResult')
            : null,
      );
      await encoder.build();
      expect(encoder.inputs.containsKey('consumeResult'), retained);
      unawaited(Simulator.run());
      await clk.nextPosedge;
      reset.inject(0);
      frame.data.inject(0x53);
      frame.start.inject(1);
      frame.last.inject(1);
      accept.inject(1);
      await clk.nextPosedge;
      await clk.nextNegedge;
      expect(encoder.canAccept.value, LogicValue.zero);

      // Offers during division must not replace the accepted message.
      frame.data.inject(0);
      frame.start.inject(0);
      for (var cycle = 0; cycle < code.fullLength; cycle++) {
        await clk.nextNegedge;
        if (encoder.resultValid.value == LogicValue.one) {
          break;
        }
      }
      accept.inject(0);
      expect(encoder.resultValid.value, LogicValue.one);
      expect(
          encoder.result.data.value.toBigInt(), code.encode(BigInt.from(0x53)));
      expect(encoder.result.start.value, LogicValue.one);
      expect(encoder.result.last.value, LogicValue.one);
      await clk.nextPosedge;
      expect(encoder.resultValid.value,
          retained ? LogicValue.one : LogicValue.zero);
      if (retained) {
        expect(encoder.result.data.value.toBigInt(),
            code.encode(BigInt.from(0x53)));
        consume.inject(1);
        await clk.nextPosedge;
        expect(encoder.resultValid.value, LogicValue.zero);
      }

      // Reset aborts an in-progress block without publishing a result.
      accept.inject(1);
      await clk.nextPosedge;
      accept.inject(0);
      reset.inject(1);
      await clk.nextPosedge;
      reset.inject(0);
      for (var cycle = 0; cycle <= code.parityBits; cycle++) {
        await clk.nextPosedge;
        expect(encoder.resultValid.value, LogicValue.zero);
      }
      expect(encoder.canAccept.value, LogicValue.one);
      await Simulator.endSimulation();
    });
  }

  test('iteratively produces and holds the oracle codeword', () async {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );
    final upstream = ReadyValidCodecInterface(Logic(width: code.messageBits));
    final downstream = ReadyValidCodecInterface(Logic(width: code.length));
    final encoder = ReadyValidBchIterativeEncoder(
      clk: SimpleClockGenerator(10).clk,
      reset: Logic(),
      code: code,
      upstream: upstream,
      downstream: downstream,
    );
    final reset = encoder.input('reset');
    final clk = encoder.input('clk');
    await encoder.build();
    unawaited(Simulator.run());
    reset.inject(1);
    await clk.nextPosedge;
    reset.inject(0);
    upstream.data.data.inject(0x53);
    upstream.data.start.inject(1);
    upstream.data.last.inject(1);
    upstream.valid.inject(1);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    for (var cycle = 0; cycle < code.parityBits + 1; cycle++) {
      await clk.nextPosedge;
    }
    expect(encoder.downstream.valid.value.toInt(), equals(1));
    expect(encoder.downstream.data.data.value.toBigInt(),
        equals(code.encode(BigInt.from(0x53))));
    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(encoder.downstream.valid.value.toInt(), equals(0));
    await Simulator.endSimulation();
  });
}
