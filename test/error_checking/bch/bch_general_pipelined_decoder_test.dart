// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_general_pipelined_decoder_test.dart
// Tests for Bch General Pipelined Decoder.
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

  test('pipelines compact capacity-three correction under backpressure',
      () async {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('1011'),
      ),
      designedDistance: 7,
    );
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidCodecInterface(Logic(width: code.length));
    final downstream = ReadyValidCodecInterface(Logic(width: code.messageBits));
    final decoder = ReadyValidBchGeneralPipelinedDecoder(
      clk: clk,
      reset: reset,
      code: code,
      correctionCapacity: 3,
      upstream: upstream,
      downstream: downstream,
    );
    await decoder.build();
    unawaited(Simulator.run());

    final message = BigInt.zero;
    final received = code.encode(message) ^
        (BigInt.one << 1) ^
        (BigInt.one << 2) ^
        (BigInt.one << 4);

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
    expect(decoder.downstream.data.start.value.toInt(), equals(1));
    expect(decoder.downstream.data.last.value.toInt(), equals(1));
    expect(decoder.status.errorDetected.value.toInt(), equals(1));
    expect(decoder.status.corrected.value.toInt(), equals(1));
    expect(decoder.status.uncorrectable.value.toInt(), equals(0));
    expect(decoder.status.frameDone.value.toInt(), equals(1));
    expect(decoder.status.iterationCount.value.toInt(), equals(3));

    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(decoder.downstream.valid.value.toInt(), equals(0));
    await Simulator.endSimulation();
  });
}
