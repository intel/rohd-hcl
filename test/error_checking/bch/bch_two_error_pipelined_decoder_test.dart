// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_two_error_pipelined_decoder_test.dart
// Tests for Bch Two Error Pipelined Decoder.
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

  test('pipelines exactly-two-error correction with backpressure', () async {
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
    final decoder = ReadyValidBchTwoErrorPipelinedDecoder(
      clk: clk,
      reset: reset,
      code: code,
      upstream: upstream,
      downstream: downstream,
    );
    await decoder.build();
    unawaited(Simulator.run());

    final message = BigInt.from(0x53);
    final encoded = code.encode(message);
    final received = encoded ^ (BigInt.one << 3) ^ (BigInt.one << 7);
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
    downstream.ready.inject(1);
    await clk.nextPosedge;
    await Simulator.endSimulation();
  });
}
