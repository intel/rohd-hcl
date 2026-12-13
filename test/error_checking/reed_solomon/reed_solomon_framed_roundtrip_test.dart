// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_framed_roundtrip_test.dart
// Tests for Reed Solomon Framed Roundtrip.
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

  test('round-trips typed framed symbols through RS encode and decode',
      () async {
    final code = ReedSolomonCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('1011'),
      ),
      length: 7,
      messageSymbols: 3,
    );
    TypedLogicArray<Logic, LogicValue> symbols(int count) => TypedLogicArray(
          [count],
          ({name}) => Logic(name: name, width: code.field.degree),
          valueCodec: LogicValueCodec.logicValue,
        );
    final source = ReadyValidCodecInterface(symbols(code.messageSymbols));
    final codeword = ReadyValidCodecInterface(symbols(code.length));
    final sink = ReadyValidCodecInterface(symbols(code.messageSymbols));
    final encoder = ReedSolomonReadyValidEncoder(
      code: code,
      upstream: source,
      downstream: codeword,
    );
    final decoder = ReedSolomonReadyValidDecoder(
      code: code,
      correctionCapacity: 2,
      upstream: codeword,
      downstream: sink,
    );
    await encoder.build();
    await decoder.build();

    unawaited(Simulator.run());
    for (final (index, symbol) in source.data.data.arrayElements.indexed) {
      symbol.inject(1 << index);
    }
    source.data.start.inject(1);
    source.data.last.inject(1);
    source.valid.inject(1);
    sink.ready.inject(0);
    await Simulator.tick();

    expect(source.ready.value.toInt(), equals(0));
    expect(decoder.downstream.valid.value.toInt(), equals(1));
    expect(
        decoder.downstream.data.data.arrayElements
            .map((symbol) => symbol.value.toInt()),
        [1, 2, 4]);
    expect(decoder.downstream.data.start.value.toInt(), equals(1));
    expect(decoder.downstream.data.last.value.toInt(), equals(1));
    expect(decoder.status.errorDetected.value.toInt(), equals(0));
    expect(decoder.status.corrected.value.toInt(), equals(0));
    expect(decoder.status.uncorrectable.value.toInt(), equals(0));
    sink.ready.inject(1);
    await Simulator.tick();
    expect(source.ready.value, LogicValue.one);

    await Simulator.endSimulation();
  });
}
