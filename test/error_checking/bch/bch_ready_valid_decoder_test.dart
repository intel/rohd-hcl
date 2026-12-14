// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_ready_valid_decoder_test.dart
// Tests for Bch Ready Valid Decoder.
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

  test('decodes a framed single-bit error and reports typed status', () async {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );
    final upstream = ReadyValidCodecInterface(Logic(width: code.length));
    final downstream = ReadyValidCodecInterface(Logic(width: code.messageBits));
    final decoder = ReadyValidBchSingleErrorDecoder(
      code: code,
      upstream: upstream,
      downstream: downstream,
    );
    await decoder.build();

    final message = BigInt.from(0x53);
    final received = code.encode(message) ^ (BigInt.one << 3);
    unawaited(Simulator.run());
    upstream.data.data.inject(received);
    upstream.data.start.inject(1);
    upstream.data.last.inject(1);
    upstream.valid.inject(1);
    downstream.ready.inject(1);
    await Simulator.tick();

    expect(decoder.downstream.valid.value.toInt(), equals(1));
    expect(decoder.downstream.data.data.value.toBigInt(), equals(message));
    expect(decoder.downstream.data.start.value.toInt(), equals(1));
    expect(decoder.downstream.data.last.value.toInt(), equals(1));
    expect(decoder.status.errorDetected.value.toInt(), equals(1));
    expect(decoder.status.corrected.value.toInt(), equals(1));
    expect(decoder.status.uncorrectable.value.toInt(), equals(0));
    expect(decoder.status.frameDone.value.toInt(), equals(1));

    await Simulator.endSimulation();
  });
}
