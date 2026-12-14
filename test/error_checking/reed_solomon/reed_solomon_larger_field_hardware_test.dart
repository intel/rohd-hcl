// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_larger_field_hardware_test.dart
// Tests for Reed Solomon Larger Field Hardware.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../environment/icarus_test_utils.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('encodes and corrects two errors in a GF(2^4) RS code', () async {
    final field = BinaryExtensionField(
      modulus: BinaryPolynomial.fromBinary('10011'),
    );
    final code = ReedSolomonCode(
      field: field,
      length: 15,
      messageSymbols: 11,
    );
    final message = [
      for (var index = 0; index < code.messageSymbols; index++)
        field.elementFromInt((index * 3 + 1) & 0xf),
    ];
    final expectedCodeword = code.encode(message);
    var packedMessage = BigInt.zero;
    var packedExpected = BigInt.zero;
    for (var index = 0; index < message.length; index++) {
      packedMessage |= message[index].value << (index * field.degree);
    }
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
          {'message': packedMessage},
          {'codeword': packedExpected},
        ),
      ],
    );
    checkIverilogVector(
      encoder,
      [
        Vector(
          {'message': packedMessage},
          {'codeword': packedExpected},
        ),
      ],
    );

    final received = [...expectedCodeword];
    received[2] += field.elementFromInt(7);
    received[11] += field.elementFromInt(9);
    var packedReceived = BigInt.zero;
    for (var index = 0; index < received.length; index++) {
      packedReceived |= received[index].value << (index * field.degree);
    }
    await Simulator.reset();
    final decoder = ReedSolomonDecoder(
      Logic(width: code.length * field.degree),
      code: code,
      correctionCapacity: 2,
    );
    await decoder.build();
    await SimCompare.checkFunctionalVector(
      decoder,
      [
        Vector(
          {'received': packedReceived},
          {
            'message': packedMessage,
            'errorDetected': 1,
            'correctedValid': 1,
            'uncorrectable': 0,
          },
        ),
      ],
    );
    checkIverilogVector(
      decoder,
      [
        Vector(
          {'received': packedReceived},
          {
            'message': packedMessage,
            'errorDetected': 1,
            'correctedValid': 1,
            'uncorrectable': 0,
          },
        ),
      ],
    );
  });
}
