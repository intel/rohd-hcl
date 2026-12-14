// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// block_interleaver_test.dart
// Tests for Block Interleaver.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../environment/icarus_test_utils.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('interleaves and deinterleaves rectangular packed blocks', () async {
    final input = Logic(width: 12 * 4);
    final interleaver = BlockInterleaver(
      input,
      rows: 3,
      columns: 4,
      elementWidth: 4,
    );
    await interleaver.build();

    var packedInput = BigInt.zero;
    for (var index = 0; index < 12; index++) {
      packedInput |= BigInt.from(index) << (index * 4);
    }
    var packedInterleaved = BigInt.zero;
    for (final index in [0, 4, 8, 1, 5, 9, 2, 6, 10, 3, 7, 11]) {
      packedInterleaved |= BigInt.from(index) <<
          ([0, 4, 8, 1, 5, 9, 2, 6, 10, 3, 7, 11].indexOf(index) * 4);
    }
    final vectors = [
      Vector(
        {'data_in': packedInput},
        {'result': packedInterleaved},
      ),
    ];
    await SimCompare.checkFunctionalVector(interleaver, vectors);
    checkIverilogVector(interleaver, vectors);
    await Simulator.reset();
    final deinterleaver = BlockInterleaver(
      Logic(width: 12 * 4),
      rows: 3,
      columns: 4,
      elementWidth: 4,
      deinterleave: true,
    );
    await deinterleaver.build();
    await SimCompare.checkFunctionalVector(
      deinterleaver,
      [
        Vector(
          {'data_in': packedInterleaved},
          {'result': packedInput},
        ),
      ],
    );
  });
}
