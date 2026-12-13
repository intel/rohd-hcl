// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_berlekamp_massey_test.dart
// Tests for Reed Solomon Berlekamp Massey.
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

  test('locates one unknown error from modified syndromes', () async {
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
    received[1] += field.one;
    received[4] += field.elementFromInt(2);
    final syndromes = code.syndromes(received);
    final erasure = code.erasureLocator([4]);
    final modified = [
      for (var index = 1; index < syndromes.length; index++)
        syndromes[index] + erasure[1] * syndromes[index - 1],
    ];
    var packed = BigInt.zero;
    for (var index = 0; index < modified.length; index++) {
      packed |= modified[index].value << (index * field.degree);
    }
    final expected =
        BigInt.one | (field.x.pow(BigInt.one).value << field.degree);
    final dut = ReedSolomonBerlekampMassey(
      Logic(width: modified.length * field.degree),
      field: field,
      correctionCapacity: 1,
    );
    await dut.build();
    await SimCompare.checkFunctionalVector(
      dut,
      [
        Vector(
          {'syndromes': packed},
          {'locator': expected, 'locatorDegree': 1, 'valid': 1},
        ),
      ],
    );
  });

  test('matches a two-error locator from the full syndrome sequence', () async {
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
    final syndromes = code.syndromes(received);
    var packedSyndromes = BigInt.zero;
    for (var index = 0; index < syndromes.length; index++) {
      packedSyndromes |= syndromes[index].value << (index * field.degree);
    }
    final positions = [1, 4];
    final coefficients = [
      field.one,
      field.x.pow(BigInt.from(positions[0])) +
          field.x.pow(BigInt.from(positions[1])),
      field.x.pow(BigInt.from(positions[0])) *
          field.x.pow(BigInt.from(positions[1])),
    ];
    var expected = BigInt.zero;
    for (var index = 0; index < coefficients.length; index++) {
      expected |= coefficients[index].value << (index * field.degree);
    }
    final dut = ReedSolomonBerlekampMassey(
      Logic(width: syndromes.length * field.degree),
      field: field,
      correctionCapacity: 2,
    );
    await dut.build();
    await SimCompare.checkFunctionalVector(
      dut,
      [
        Vector(
          {'syndromes': packedSyndromes},
          {
            'locator': expected,
            'locatorDegree': 2,
            'valid': 1,
          },
        ),
      ],
    );
  });
}
