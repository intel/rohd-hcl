// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reed_solomon_modified_syndrome_test.dart
// Tests for Reed Solomon Modified Syndrome.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('matches the modified-syndrome oracle for one erasure', () async {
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
    final encoded = code.encode(message);
    final received = [...encoded];
    received[1] += field.one;
    received[4] += field.elementFromInt(2);
    final syndromes = code.syndromes(received);
    final erasure = code.erasureLocator([4]);
    final modified = <GfValue>[];
    for (var index = 1; index < syndromes.length; index++) {
      modified.add(syndromes[index] + erasure[1] * syndromes[index - 1]);
    }

    var packedSyndromes = BigInt.zero;
    for (var index = 0; index < syndromes.length; index++) {
      packedSyndromes |= syndromes[index].value << (index * field.degree);
    }
    var packedErasure = BigInt.zero;
    for (var index = 0; index < erasure.length; index++) {
      packedErasure |= erasure[index].value << (index * field.degree);
    }
    var packedModified = BigInt.zero;
    for (var index = 0; index < modified.length; index++) {
      packedModified |= modified[index].value << (index * field.degree);
    }

    final dut = ReedSolomonModifiedSyndrome(
      Logic(width: code.paritySymbols * field.degree),
      Logic(width: 2 * field.degree),
      code: code,
      erasureCount: 1,
    );
    await dut.build();
    await SimCompare.checkFunctionalVector(
      dut,
      [
        Vector(
          {
            'syndromes': packedSyndromes,
            'erasureLocator': packedErasure,
          },
          {'modifiedSyndromes': packedModified},
        ),
      ],
    );
  });
}
