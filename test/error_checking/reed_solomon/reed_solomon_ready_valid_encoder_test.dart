// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_ready_valid_encoder_test.dart
// Tests for Reed Solomon Ready Valid Encoder.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('encodes a framed message and holds it under backpressure', () async {
    final code = ReedSolomonCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('1011'),
      ),
      length: 7,
      messageSymbols: 3,
    );
    final upstream = ReadyValidCodecInterface(
      Logic(width: code.messageSymbols * code.field.degree),
    );
    final downstream = ReadyValidCodecInterface(
      Logic(width: code.length * code.field.degree),
    );
    final encoder = ReedSolomonReadyValidEncoder(
      code: code,
      upstream: upstream,
      downstream: downstream,
    );
    await encoder.build();

    final message = [
      code.field.elementFromInt(1),
      code.field.elementFromInt(2),
      code.field.elementFromInt(4),
    ];
    final expected = code.encode(message);
    var packedMessage = BigInt.zero;
    var packedExpected = BigInt.zero;
    for (var index = 0; index < message.length; index++) {
      packedMessage |= message[index].value << (index * code.field.degree);
    }
    for (var index = 0; index < expected.length; index++) {
      packedExpected |= expected[index].value << (index * code.field.degree);
    }

    unawaited(Simulator.run());
    upstream.data.data.inject(packedMessage);
    upstream.data.start.inject(1);
    upstream.data.last.inject(1);
    upstream.valid.inject(1);
    downstream.ready.inject(0);
    await Simulator.tick();

    expect(encoder.downstream.valid.value.toInt(), equals(1));
    expect(
        encoder.downstream.data.data.value.toBigInt(), equals(packedExpected));
    expect(encoder.downstream.data.start.value.toInt(), equals(1));
    expect(encoder.downstream.data.last.value.toInt(), equals(1));

    await Simulator.endSimulation();
  });
}
