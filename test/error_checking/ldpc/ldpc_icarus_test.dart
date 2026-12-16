// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ldpc_icarus_test.dart
// Generated-SystemVerilog comparisons for LDPC combinational hardware.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_encoder.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_syndrome_calculator.dart';
import 'package:test/test.dart';

void main() {
  setUp(() async {
    await Simulator.reset();
  });

  tearDown(() async {
    await Simulator.reset();
  });

  test('systematic encoder matches Icarus', () async {
    if (!SimCompare.canRunIcarus()) {
      return;
    }
    final code = _smallQcCode();
    final encoder = LdpcEncoder(
      Logic(width: code.messageBits),
      code: code,
    );
    await encoder.build();
    SimCompare.checkIverilogVector(
      encoder,
      [
        for (var message = 0; message < 1 << code.messageBits; message++)
          Vector(
            {'message': message},
            {'codeword': code.encode(BigInt.from(message))},
          ),
      ],
    );
  });

  test('syndrome calculator matches Icarus', () async {
    if (!SimCompare.canRunIcarus()) {
      return;
    }
    final code = _smallQcCode();
    final calculator = LdpcSyndromeCalculator(
      Logic(width: code.length),
      code: code,
    );
    await calculator.build();
    final encoded = code.encode(BigInt.from(0x2d));
    final corrupted = encoded ^ (BigInt.one << 1);
    final expectedSyndrome = code.syndrome(corrupted);
    SimCompare.checkIverilogVector(
      calculator,
      [
        Vector(
          {'codeword': encoded},
          {
            'syndrome': 0,
            'validCodeword': 1,
            'unsatisfiedCheckCount': 0,
          },
        ),
        Vector(
          {'codeword': corrupted},
          {
            'syndrome': expectedSyndrome,
            'validCodeword': 0,
            'unsatisfiedCheckCount': _populationCount(expectedSyndrome),
          },
        ),
      ],
    );
  });
}

QcLdpcCode _smallQcCode() => QcLdpcCode(
      baseMatrix: const [
        [0, 0, 0, -1],
        [0, 1, -1, 0],
      ],
      liftingSize: 3,
      parityBlockColumns: const [2, 3],
    );

int _populationCount(BigInt value) {
  var count = 0;
  while (value != BigInt.zero) {
    count++;
    value &= value - BigInt.one;
  }
  return count;
}
