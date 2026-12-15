// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_syndrome_calculator_test.dart
// Tests for Bch Syndrome Calculator.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('matches software syndromes for clean and corrupted codewords',
      () async {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );
    final codeword = Logic(width: code.length);
    final calculator = BchSyndromeCalculator(codeword, code: code);
    await calculator.build();

    final clean = code.encode(BigInt.from(0x53));
    final corrupted = clean ^ (BigInt.one << 3);
    final vectors = [
      Vector(
        {'codeword': clean},
        {'syndromes': _pack(code.syndromes(clean), code.field.degree)},
      ),
      Vector(
        {'codeword': corrupted},
        {'syndromes': _pack(code.syndromes(corrupted), code.field.degree)},
      ),
    ];
    await SimCompare.checkFunctionalVector(calculator, vectors);
  });

  test('settles across unrelated shortened BCH(26,16) words', () async {
    final code = BchCode(
      field: BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(0x25))),
      designedDistance: 5,
      shortening: 5,
    );
    final calculator =
        BchSyndromeCalculator(Logic(width: code.length), code: code);
    await calculator.build();
    final vectors = [
      for (final word in [
        0,
        for (var bit = 0; bit < code.length; bit++) 1 << bit,
        0x4912f6,
        0x888bd8,
        0x3eaaa55,
        0x0155aaa,
      ])
        Vector(
          {'codeword': word},
          {
            'syndromes': _pack(
              code.syndromes(BigInt.from(word)),
              code.field.degree,
            ),
          },
        ),
    ];
    await SimCompare.checkFunctionalVector(calculator, vectors);
    SimCompare.checkIverilogVector(calculator, vectors);
  });
}

BigInt _pack(List<GfValue> syndromes, int width) {
  var packed = BigInt.zero;
  for (var index = 0; index < syndromes.length; index++) {
    packed |= syndromes[index].value << (index * width);
  }
  return packed;
}
