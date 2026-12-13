// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_erasure_ready_valid_decoder_test.dart
// Tests for Reed Solomon Erasure Ready Valid Decoder.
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

  test('decodes a framed erasure and unknown error under backpressure',
      () async {
    final code = ReedSolomonCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('1011'),
      ),
      length: 7,
      messageSymbols: 3,
    );
    final upstream = ReadyValidCodecInterface(
      Logic(width: code.length * code.field.degree),
    );
    final downstream = ReadyValidCodecInterface(
      Logic(width: code.messageSymbols * code.field.degree),
    );
    final erasureMask = Logic(width: code.length);
    final decoder = ReedSolomonErasureReadyValidDecoder(
      code: code,
      erasureCount: 1,
      unknownErrorCapacity: 1,
      upstream: upstream,
      downstream: downstream,
      erasureMask: erasureMask,
    );
    await decoder.build();

    final message = [
      code.field.elementFromInt(1),
      code.field.elementFromInt(2),
      code.field.elementFromInt(4),
    ];
    final received = [...code.encode(message)];
    received[1] += code.field.elementFromInt(3);
    received[4] += code.field.elementFromInt(5);
    var packedReceived = BigInt.zero;
    for (var index = 0; index < received.length; index++) {
      packedReceived |= received[index].value << (index * code.field.degree);
    }

    unawaited(Simulator.run());
    upstream.data.data.inject(packedReceived);
    upstream.data.start.inject(1);
    upstream.data.last.inject(1);
    upstream.valid.inject(1);
    erasureMask.inject(1 << 1);
    downstream.ready.inject(0);
    await Simulator.tick();

    expect(decoder.downstream.valid.value.toInt(), equals(1));
    expect(decoder.downstream.data.data.value.toBigInt(),
        equals(BigInt.from(273)));
    expect(decoder.status.errorDetected.value.toInt(), equals(1));
    expect(decoder.status.corrected.value.toInt(), equals(1));
    expect(decoder.status.uncorrectable.value.toInt(), equals(0));
    expect(decoder.status.frameDone.value.toInt(), equals(1));

    await Simulator.endSimulation();
  });
}
