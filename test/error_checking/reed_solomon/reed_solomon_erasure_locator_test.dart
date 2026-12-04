// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_erasure_locator_test.dart
// Tests for Reed Solomon Erasure Locator.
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

  test('builds an erasure locator from a symbol mask', () async {
    final field = BinaryExtensionField(
      modulus: BinaryPolynomial.fromBinary('1011'),
    );
    final code = ReedSolomonCode(
      field: field,
      length: 7,
      messageSymbols: 3,
    );
    final mask = Logic(width: code.length);
    final dut = ReedSolomonErasureLocator(
      mask,
      code: code,
      erasureCount: 2,
    );
    await dut.build();

    final oracle = code.erasureLocator([1, 4]);
    var expected = BigInt.zero;
    for (var index = 0; index < oracle.length; index++) {
      expected |= oracle[index].value << (index * field.degree);
    }

    await SimCompare.checkFunctionalVector(
      dut,
      [
        Vector(
          {'erasureMask': (1 << 1) | (1 << 4)},
          {'locator': expected},
        ),
      ],
    );
  });
}
