// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_shortened_hardware_test.dart
// Tests for Reed Solomon Shortened Hardware.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('encodes and corrects a shortened RS codeword', () async {
    final field = BinaryExtensionField(
      modulus: BinaryPolynomial.fromBinary('1011'),
    );
    final code = ReedSolomonCode(
      field: field,
      length: 5,
      messageSymbols: 3,
      shortening: 2,
    );
    final message = [
      field.elementFromInt(1),
      field.elementFromInt(2),
      field.elementFromInt(4),
    ];
    final expectedCodeword = code.encode(message);
    var packedExpected = BigInt.zero;
    for (var index = 0; index < expectedCodeword.length; index++) {
      packedExpected |= expectedCodeword[index].value << (index * field.degree);
    }

    final encoder = ReedSolomonEncoder(
      Logic(width: code.messageSymbols * field.degree),
      code: code,
    );
    await encoder.build();
    await SimCompare.checkFunctionalVector(
      encoder,
      [
        Vector(
          {'message': 1 | (2 << 3) | (4 << 6)},
          {'codeword': packedExpected},
        ),
      ],
    );

    final received = [...expectedCodeword];
    received[2] += field.elementFromInt(3);
    var packedReceived = BigInt.zero;
    for (var index = 0; index < received.length; index++) {
      packedReceived |= received[index].value << (index * field.degree);
    }
    await Simulator.reset();
    final decoder = ReedSolomonDecoder(
      Logic(width: code.length * field.degree),
      code: code,
      correctionCapacity: 1,
    );
    await decoder.build();
    await SimCompare.checkFunctionalVector(
      decoder,
      [
        Vector(
          {'received': packedReceived},
          {
            'message': 1 | (2 << 3) | (4 << 6),
            'errorDetected': 1,
            'correctedValid': 1,
            'uncorrectable': 0,
          },
        ),
      ],
    );
  });

  test('retains the systematic symbols with a non-default generator', () async {
    final field =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(0x25)));
    final code = ReedSolomonCode(
      field: field,
      length: 18,
      messageSymbols: 12,
      firstRoot: 29,
      shortening: 13,
    );
    final message = Logic(width: code.messageSymbols * field.degree);
    final encoder = ReedSolomonEncoder(message, code: code);
    await encoder.build();

    BigInt pack(List<GfValue> symbols) => symbols.indexed.fold(
          BigInt.zero,
          (word, entry) => word | (entry.$2.value << (entry.$1 * field.degree)),
        );
    final inputs = [
      BigInt.zero,
      for (var bit = 0; bit < message.width; bit++) BigInt.one << bit,
      for (final seed in [5, 23])
        pack([
          for (var index = 0; index < code.messageSymbols; index++)
            field.elementFromInt((seed * (index + 1)) & 31),
        ]),
    ];
    final vectors = <Vector>[];
    for (final input in inputs) {
      final expected = code.encode([
        for (var index = 0; index < code.messageSymbols; index++)
          field.element((input >> (index * field.degree)) & field.elementMask),
      ]);
      vectors.add(Vector(
        {'message': input},
        {'codeword': pack(expected)},
      ));
    }
    await SimCompare.checkFunctionalVector(encoder, vectors);
    SimCompare.checkIverilogVector(encoder, vectors);
  });
}
