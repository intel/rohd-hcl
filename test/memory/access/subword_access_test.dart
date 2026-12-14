// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// subword_access_test.dart
// Tests for aligned subword loads, stores, and byte masks.
//
// 2026 December 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  for (final bytes in [1, 4, 8]) {
    test('subword steering across all $bytes lanes and sizes', () async {
      final width = bytes * 8;
      final word = Logic(width: width);
      final store = Logic(width: width);
      final offset = Logic(width: widthFor(bytes));
      final size = Logic(width: 3);
      final signed = Logic();
      final dut = SubwordAccess(
          word: word,
          storeData: store,
          byteOffset: offset,
          sizeLog2: size,
          signedLoad: signed);
      await dut.build();
      final data =
          BigInt.parse('928314f5d647b889', radix: 16).toUnsigned(width);
      word.put(data);
      store.put(0xabcd);
      for (var index = 0; index < 1 << offset.width; index++) {
        offset.put(index);
        for (var exponent = 0; exponent < 5; exponent++) {
          size.put(exponent);
          final count = 1 << exponent;
          final fits = index % count == 0 && index + count <= bytes;
          expect(dut.aligned.value.toBool(), fits);
          expect(dut.byteEnable.value.toInt(),
              fits ? ((1 << count) - 1) << index : 0);
          if (fits) {
            expect(dut.writeData.value.toBigInt(),
                (BigInt.from(0xabcd) << (8 * index)).toUnsigned(width));
            final part = (data >> (8 * index)).toUnsigned(8 * count);
            for (final sign in [false, true]) {
              signed.put(sign);
              expect(dut.loadData.value.toBigInt(),
                  sign ? part.toSigned(8 * count).toUnsigned(width) : part);
            }
          }
        }
      }
    });
  }
}
