// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_erasure_ready_valid_decoder_simcompare_test.dart
// Tests for Reed Solomon Erasure Ready Valid Decoder Simcompare.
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

  test('framed erasure RS decoder matches generated RTL', () async {
    final field = BinaryExtensionField(
      modulus: BinaryPolynomial.fromBinary('1011'),
    );
    final code = ReedSolomonCode(field: field, length: 7, messageSymbols: 3);
    final upstream = ReadyValidCodecInterface(
      Logic(width: code.length * field.degree),
    );
    final downstream = ReadyValidCodecInterface(
      Logic(width: code.messageSymbols * field.degree),
    );
    final erasureMask = Logic(width: code.length);
    final decoder = ReadyValidReedSolomonErasureDecoder(
      code: code,
      erasureCount: 1,
      unknownErrorCapacity: 1,
      upstream: upstream,
      downstream: downstream,
      erasureMask: erasureMask,
    );
    await decoder.build();

    final encoded = [
      ...code.encode([
        field.elementFromInt(1),
        field.elementFromInt(2),
        field.elementFromInt(4),
      ])
    ];
    encoded[1] += field.elementFromInt(3);
    encoded[4] += field.elementFromInt(5);
    var packedReceived = BigInt.zero;
    for (var index = 0; index < encoded.length; index++) {
      packedReceived |= encoded[index].value << (index * field.degree);
    }
    final outputFrame =
        BigInt.from(273) | (BigInt.one << 9) | (BigInt.one << 10);
    final vectors = [
      Vector(
        {
          'upstream_valid': 1,
          'upstream__s_codec_frame':
              packedReceived | (BigInt.one << 21) | (BigInt.one << 22),
          'erasureMask': 1 << 1,
          'downstream_ready': 0,
        },
        {
          'upstream_ready': 0,
          'downstream_valid': 1,
          'downstream__s_codec_frame': outputFrame,
          'status': 11,
        },
      ),
      Vector(
        {
          'upstream_valid': 1,
          'upstream__s_codec_frame':
              packedReceived | (BigInt.one << 21) | (BigInt.one << 22),
          'erasureMask': 1 << 1,
          'downstream_ready': 1,
        },
        {
          'upstream_ready': 1,
          'downstream_valid': 1,
          'downstream__s_codec_frame': outputFrame,
          'status': 11,
        },
      ),
    ];
    await SimCompare.checkFunctionalVector(decoder, vectors);
    checkIverilogVector(decoder, vectors);
  });
}
