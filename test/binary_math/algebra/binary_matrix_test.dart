// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// binary_matrix_test.dart
// Tests for matrices over GF(2).
//
// 2026 December 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('transposes and indexes packed rows', () {
    final matrix = BinaryMatrix(
      [BigInt.from(5), BigInt.from(6)],
      columnCount: 3,
    );

    expect(matrix.rowCount, 2);
    expect(matrix.entry(0, 0), isTrue);
    expect(matrix.entry(0, 1), isFalse);
    expect(
      matrix.transpose(),
      BinaryMatrix(
        [BigInt.one, BigInt.from(2), BigInt.from(3)],
        columnCount: 2,
      ),
    );
  });

  test('parses rows while preserving leading-zero width', () {
    final matrix = BinaryMatrix.fromBinaryRows(const [
      '00101',
      '11_000',
    ]);

    expect(matrix.columnCount, 5);
    expect(matrix.rows, [BigInt.from(5), BigInt.from(24)]);
    expect(matrix.rowValue(0), LogicValue.ofString('00101'));
    expect(matrix.rowValue(1), LogicValue.ofString('11000'));
    expect(matrix.rowValues, [
      LogicValue.ofString('00101'),
      LogicValue.ofString('11000'),
    ]);
    expect(matrix.rowConst(0).value, LogicValue.ofString('00101'));
  });

  test('parses equal-width radix strings and ROHD values', () {
    final fromRadix = BinaryMatrix.fromRadixRows(const [
      "5'b00101",
      "5'h18",
    ]);
    final fromValues = BinaryMatrix.fromLogicValueRows([
      LogicValue.ofString('00101'),
      LogicValue.ofString('11000'),
    ]);

    expect(fromRadix, fromValues);
    expect(fromRadix.columnCount, 5);
    expect(fromRadix.rows, [BigInt.from(5), BigInt.from(24)]);
  });

  test('converts packed rows through ROHD array value and signal types', () {
    final matrix = BinaryMatrix.fromBinaryRows(const ['00101', '11000']);
    final valueArray = matrix.rowValueArray;
    final fromValueArray = BinaryMatrix.fromLogicValueArray(valueArray);
    final logicArray =
        matrix.toLogicArray(name: 'matrixRows', numUnpackedDimensions: 1);

    expect(valueArray.dimensions, [2]);
    expect(valueArray.elementWidth, 5);
    expect(valueArray.arrayValues, [
      LogicValue.ofString('00101'),
      LogicValue.ofString('11000'),
    ]);
    expect(fromValueArray, matrix);
    expect(logicArray, isA<LogicArray>());
    expect(logicArray.dimensions, [2]);
    expect(logicArray.elementWidth, 5);
    expect(logicArray.numUnpackedDimensions, 1);
    expect(logicArray.value.arrayValues, valueArray.arrayValues);
  });

  test('multiplies matrices and packed vectors over GF(2)', () {
    final left = BinaryMatrix(
      [BigInt.from(5), BigInt.from(3)],
      columnCount: 3,
    );
    final right = BinaryMatrix(
      [
        BigInt.one,
        BigInt.from(2),
        BigInt.from(3),
      ],
      columnCount: 2,
    );

    expect(
      left * right,
      BinaryMatrix([BigInt.from(2), BigInt.from(3)], columnCount: 2),
    );
    expect(left.multiplyVector(BigInt.from(6)), BigInt.from(3));
  });

  test('computes rank and preserves identity multiplication', () {
    final matrix = BinaryMatrix(
      [
        BigInt.from(13),
        BigInt.from(11),
        BigInt.from(6),
      ],
      columnCount: 4,
    );

    expect(matrix.rank, 2);
    expect(BinaryMatrix.identity(3) * matrix, matrix);
    expect(matrix * BinaryMatrix.identity(4), matrix);
  });

  test('adds matrices and produces stable configuration signatures', () {
    final left = BinaryMatrix([BigInt.one, BigInt.from(2)], columnCount: 2);
    final right = BinaryMatrix([BigInt.from(3), BigInt.one], columnCount: 2);

    expect(
      left + right,
      BinaryMatrix([BigInt.from(2), BigInt.from(3)], columnCount: 2),
    );
    expect(left.configurationSignature, left.configurationSignature);
    expect(left.configurationSignature, isNot(right.configurationSignature));
  });

  test('rejects invalid shapes and values', () {
    expect(
      () => BinaryMatrix(const [], columnCount: 1),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => BinaryMatrix([BigInt.from(4)], columnCount: 2),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => BinaryMatrix.identity(2) * BinaryMatrix.identity(3),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => BinaryMatrix.identity(2).multiplyVector(BigInt.from(4)),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => BinaryMatrix.fromBinaryRows(const ['001', '11']),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => BinaryMatrix.fromBinaryRows(const ['001', '1x1']),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => BinaryMatrix.fromRadixRows(const ["5'b00101", "4'h8"]),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => BinaryMatrix.fromLogicValueRows([
        LogicValue.ofString('001'),
        LogicValue.ofString('1x1'),
      ]),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => BinaryMatrix.fromLogicValueArray(
        LogicValueArray.fromInts(
          const [
            [1],
          ],
          elementWidth: 3,
        ),
      ),
      throwsA(isA<RohdHclException>()),
    );
  });
}
