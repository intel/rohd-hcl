// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_erasure_decoder_test.dart
// Tests for Reed Solomon Erasure Decoder.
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

  for (final (erasureCount, errorCapacity) in [
    (0, 1),
    (0, 2),
    (1, 1),
    (2, 1)
  ]) {
    test('corrects $erasureCount erasures and $errorCapacity unknown errors',
        () async {
      final field = BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('1011'),
      );
      final code = ReedSolomonCode(field: field, length: 7, messageSymbols: 3);
      final message = [
        field.elementFromInt(1),
        field.elementFromInt(2),
        field.elementFromInt(4),
      ];
      final received = [...code.encode(message)];
      var mask = 0;
      for (var index = 0; index < erasureCount; index++) {
        received[index + 1] += field.elementFromInt(index + 2);
        mask |= 1 << (index + 1);
      }
      for (var index = 0; index < errorCapacity; index++) {
        received[index + 4] += field.elementFromInt(index + 3);
      }
      var packedReceived = BigInt.zero;
      for (var index = 0; index < received.length; index++) {
        packedReceived |= received[index].value << (index * field.degree);
      }
      var expectedMessage = BigInt.zero;
      for (var index = 0; index < message.length; index++) {
        expectedMessage |= message[index].value << (index * field.degree);
      }
      final dut = ReedSolomonErasureDecoder(
        Logic(width: code.length * field.degree),
        Logic(width: code.length),
        code: code,
        erasureCount: erasureCount,
        unknownErrorCapacity: errorCapacity,
      );
      await dut.build();
      await SimCompare.checkFunctionalVector(dut, [
        Vector({
          'received': packedReceived,
          'erasureMask': mask
        }, {
          'message': expectedMessage,
          'correctedValid': 1,
          'uncorrectable': 0,
        }),
      ]);
    });
  }

  test('corrects one erasure and one unknown error', () async {
    final field = BinaryExtensionField(
      modulus: BinaryPolynomial.fromBinary('1011'),
    );
    final code = ReedSolomonCode(
      field: field,
      length: 7,
      messageSymbols: 3,
    );
    final message = [
      field.elementFromInt(1),
      field.elementFromInt(2),
      field.elementFromInt(4),
    ];
    final received = [...code.encode(message)];
    received[1] += field.elementFromInt(3);
    received[4] += field.elementFromInt(5);
    var packedReceived = BigInt.zero;
    for (var index = 0; index < received.length; index++) {
      packedReceived |= received[index].value << (index * field.degree);
    }
    var expectedMessage = BigInt.zero;
    for (var index = 0; index < message.length; index++) {
      expectedMessage |= message[index].value << (index * field.degree);
    }

    final receivedInput = Logic(width: code.length * field.degree);
    final erasureMask = Logic(width: code.length);
    final dut = ReedSolomonErasureDecoder(
      receivedInput,
      erasureMask,
      code: code,
      erasureCount: 1,
      unknownErrorCapacity: 1,
    );
    await dut.build();
    await SimCompare.checkFunctionalVector(
      dut,
      [
        Vector(
          {
            'received': packedReceived,
            'erasureMask': 1 << 1,
          },
          {
            'message': expectedMessage,
            'correctedValid': 1,
            'uncorrectable': 0,
          },
        ),
      ],
    );
  });

  test('corrects an erasure when no unknown error remains', () async {
    final field = BinaryExtensionField(
      modulus: BinaryPolynomial.fromBinary('1011'),
    );
    final code = ReedSolomonCode(
      field: field,
      length: 7,
      messageSymbols: 3,
    );
    final message = [
      field.elementFromInt(1),
      field.elementFromInt(2),
      field.elementFromInt(4),
    ];
    final received = [...code.encode(message)];
    received[1] += field.elementFromInt(3);
    var packedReceived = BigInt.zero;
    for (var index = 0; index < received.length; index++) {
      packedReceived |= received[index].value << (index * field.degree);
    }
    var expectedMessage = BigInt.zero;
    for (var index = 0; index < message.length; index++) {
      expectedMessage |= message[index].value << (index * field.degree);
    }

    final receivedInput = Logic(width: code.length * field.degree);
    final erasureMask = Logic(width: code.length);
    final dut = ReedSolomonErasureDecoder(
      receivedInput,
      erasureMask,
      code: code,
      erasureCount: 1,
      unknownErrorCapacity: 1,
    );
    await dut.build();
    await SimCompare.checkFunctionalVector(
      dut,
      [
        Vector(
          {
            'received': packedReceived,
            'erasureMask': 1 << 1,
          },
          {
            'message': expectedMessage,
            'correctedValid': 1,
            'uncorrectable': 0,
          },
        ),
      ],
    );
  });
}
