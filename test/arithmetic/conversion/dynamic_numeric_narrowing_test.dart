// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// dynamic_numeric_narrowing_test.dart
// Tests for runtime numeric narrowing and rounding.
//
// 2026 November 23
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../environment/icarus_test_utils.dart';

int _reference(int bits, int shift,
    {required bool signed,
    required int outputWidth,
    required NumericRoundingMode rounding,
    required NumericOverflowMode overflow}) {
  final value = signed ? bits.toSigned(4) : bits;
  final negative = value < 0;
  final magnitude = value.abs();
  final quotient = magnitude >> shift;
  final remainder = magnitude & ((1 << shift) - 1);
  final half = shift == 0 ? 0 : 1 << (shift - 1);
  final increment = switch (rounding) {
    NumericRoundingMode.truncate || NumericRoundingMode.towardZero => false,
    NumericRoundingMode.nearestEven =>
      shift != 0 && (remainder > half || (remainder == half && quotient.isOdd)),
    NumericRoundingMode.nearestTiesAway => shift != 0 && remainder >= half,
    NumericRoundingMode.towardPositiveInfinity => !negative && remainder != 0,
    NumericRoundingMode.towardNegativeInfinity => negative && remainder != 0,
  };
  final rounded = (negative ? -1 : 1) * (quotient + (increment ? 1 : 0));
  final minimum = signed ? -(1 << (outputWidth - 1)) : 0;
  final maximum =
      signed ? (1 << (outputWidth - 1)) - 1 : (1 << outputWidth) - 1;
  final result = overflow == NumericOverflowMode.saturate
      ? rounded.clamp(minimum, maximum)
      : rounded;
  // Match the packed {result, overflowed, underflowed, inexact} test port.
  return ((result & ((1 << outputWidth) - 1)) << 3) |
      (rounded > maximum ? 4 : 0) |
      (rounded < minimum ? 2 : 0) |
      (remainder != 0 ? 1 : 0);
}

typedef _Format = ({
  bool signed,
  int width,
  NumericRoundingMode rounding,
  NumericOverflowMode overflow,
});

String _portName(_Format format) =>
    '${format.signed ? 'signed' : 'unsigned'}_w${format.width}_'
    '${format.rounding.name}_${format.overflow.name}';

class _NarrowingVariants extends Module {
  _NarrowingVariants(Logic value, Logic shift, List<_Format> formats) {
    value = addInput('value', value, width: value.width);
    shift = addInput('shift', shift, width: shift.width);
    for (final format in formats) {
      final dut = DynamicNumericNarrowing(
        value,
        shift,
        outputWidth: format.width,
        signed: format.signed,
        roundingMode: format.rounding,
        overflowMode: format.overflow,
      );
      final packed =
          [dut.inexact, dut.underflowed, dut.overflowed, dut.result].rconcat();
      addOutput(_portName(format), width: packed.width) <= packed;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  test('runtime narrowing handles every shift, sign and rounding mode',
      () async {
    final formats = [
      for (final signed in [false, true])
        for (final width in [3, 6])
          for (final rounding in NumericRoundingMode.values)
            for (final overflow in NumericOverflowMode.values)
              (
                signed: signed,
                width: width,
                rounding: rounding,
                overflow: overflow
              )
    ];
    for (final shiftWidth in [1, 3]) {
      final value = Logic(width: 4);
      final shift = Logic(width: shiftWidth);
      final dut = _NarrowingVariants(value, shift, formats);
      await dut.build();
      final vectors = <Vector>[];
      for (var bits = 0; bits < 1 << value.width; bits++) {
        value.put(bits);
        for (var amount = 0; amount < 1 << shiftWidth; amount++) {
          shift.put(amount);
          final expected = <String, int>{
            for (final format in formats)
              _portName(format): _reference(bits, amount,
                  signed: format.signed,
                  outputWidth: format.width,
                  rounding: format.rounding,
                  overflow: format.overflow)
          };
          for (final entry in expected.entries) {
            final actual = dut.output(entry.key).value;
            if (!actual.isValid || actual.toInt() != entry.value) {
              fail('${entry.key}, shift width $shiftWidth: '
                  'value=$bits shift=$amount; '
                  'expected ${entry.value}, got $actual');
            }
          }
          vectors.add(Vector({'value': bits, 'shift': amount}, expected));
        }
      }
      checkIverilogVector(dut, vectors);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
