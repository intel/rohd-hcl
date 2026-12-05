// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_syndrome_calculator_test.dart
// Tests for Reed Solomon Syndrome Calculator.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('matches the Reed-Solomon syndrome oracle', () async {
    final field = BinaryExtensionField(
      modulus: BinaryPolynomial.fromBinary('1011'),
    );
    final code = ReedSolomonCode(
      field: field,
      length: 6,
      messageSymbols: 4,
      shortening: 1,
    );
    final message = [
      field.elementFromInt(1),
      field.elementFromInt(2),
      field.elementFromInt(4),
      field.elementFromInt(3),
    ];
    final encoded = code.encode(message);
    final received = [...encoded]..[2] += field.one;
    var packedReceived = BigInt.zero;
    for (var index = 0; index < received.length; index++) {
      packedReceived |= received[index].value << (index * field.degree);
    }
    final oracle = code.syndromes(received);
    var packedExpected = BigInt.zero;
    for (var index = 0; index < oracle.length; index++) {
      packedExpected |= oracle[index].value << (index * field.degree);
    }
    final dut = ReedSolomonSyndromeCalculator(
      Logic(width: code.length * field.degree),
      code: code,
    );
    await dut.build();
    await SimCompare.checkFunctionalVector(
      dut,
      [
        Vector(
          {'received': packedReceived},
          {'syndromes': packedExpected},
        ),
      ],
    );
  });
}
