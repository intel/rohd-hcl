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

  test('iteratively produces and holds the oracle codeword', () async {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );
    final upstream = ReadyValidCodecInterface(Logic(width: code.messageBits));
    final downstream = ReadyValidCodecInterface(Logic(width: code.length));
    final encoder = BchIterativeEncoder(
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
