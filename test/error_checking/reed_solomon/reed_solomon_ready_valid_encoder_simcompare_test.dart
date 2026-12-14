// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_ready_valid_encoder_simcompare_test.dart
// Tests for Reed Solomon Ready Valid Encoder Simcompare.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../environment/icarus_test_utils.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('framed RS encoder matches generated RTL', () async {
    final code = ReedSolomonCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('1011'),
      ),
      length: 7,
      messageSymbols: 3,
    );
    final upstream = ReadyValidCodecInterface(
      Logic(width: code.messageSymbols * code.field.degree),
    );
    final downstream = ReadyValidCodecInterface(
      Logic(width: code.length * code.field.degree),
    );
    final encoder = ReadyValidReedSolomonEncoder(
      code: code,
      upstream: upstream,
      downstream: downstream,
    );
    await encoder.build();

    final expected = code.encode([
      code.field.elementFromInt(1),
      code.field.elementFromInt(2),
      code.field.elementFromInt(4),
    ]);
    var packedExpected = BigInt.zero;
    for (var index = 0; index < expected.length; index++) {
      packedExpected |= expected[index].value << (index * code.field.degree);
    }
    final vectors = [
      Vector(
        {
          'upstream_valid': 1,
          'upstream__s_codec_frame':
              (1 | (2 << 3) | (4 << 6)) | (1 << 9) | (1 << 10),
          'downstream_ready': 0,
        },
        {
          'upstream_ready': 0,
          'downstream_valid': 1,
          'downstream__s_codec_frame':
              packedExpected | (BigInt.one << 21) | (BigInt.one << 22),
        },
      ),
      Vector(
        {
          'upstream_valid': 1,
          'upstream__s_codec_frame':
              (1 | (2 << 3) | (4 << 6)) | (1 << 9) | (1 << 10),
          'downstream_ready': 1,
        },
        {
          'upstream_ready': 1,
          'downstream_valid': 1,
          'downstream__s_codec_frame':
              packedExpected | (BigInt.one << 21) | (BigInt.one << 22),
        },
      ),
    ];
    await SimCompare.checkFunctionalVector(encoder, vectors);
    checkIverilogVector(encoder, vectors);
  });
}
