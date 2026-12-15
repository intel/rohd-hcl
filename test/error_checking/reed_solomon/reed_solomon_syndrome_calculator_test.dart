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
  tearDown(Simulator.reset);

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
    final dut = ReedSolomonSyndromeCalculator(
      Logic(width: code.length * field.degree),
      code: code,
    );
    await dut.build();
    await SimCompare.checkFunctionalVector(
      dut,
      [_syndromeVector(code, received)],
    );
  });

  test('preserves symbol order when shortened syndrome roots wrap', () async {
    final field =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(0x25)));
    final code = ReedSolomonCode(
      field: field,
      length: 26,
      messageSymbols: 20,
      firstRoot: 29,
      shortening: 5,
    );
    final calculator = ReedSolomonSyndromeCalculator(
      Logic(width: code.length * field.degree),
      code: code,
    );
    await calculator.build();
    final vectors = [
      _syndromeVector(code, List.filled(code.length, field.zero)),
      for (var bit = 0; bit < code.length * field.degree; bit++)
        _syndromeVector(code, [
          for (var index = 0; index < code.length; index++)
            if (index == bit ~/ field.degree)
              field.element(BigInt.one << (bit % field.degree))
            else
              field.zero,
        ]),
      for (final seed in [2, 15, 23])
        _syndromeVector(code, [
          for (var index = 0; index < code.length; index++)
            field.elementFromInt((seed + index * 13) & 31),
        ]),
    ];
    await SimCompare.checkFunctionalVector(calculator, vectors);
    SimCompare.checkIverilogVector(calculator, vectors);
  });
}

Vector _syndromeVector(ReedSolomonCode code, List<GfValue> received) => Vector(
      {'received': _pack(received, code.field.degree)},
      {'syndromes': _pack(code.syndromes(received), code.field.degree)},
    );

BigInt _pack(List<GfValue> symbols, int width) => symbols.indexed.fold(
      BigInt.zero,
      (packed, entry) => packed | (entry.$2.value << (entry.$1 * width)),
    );
