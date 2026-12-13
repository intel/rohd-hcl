// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// binary_affine_transform_test.dart
// Tests for affine transforms and linear recurrence descriptors over GF(2).
//
// 2026 December 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('composition and then preserve application ordering', () {
    final first = BinaryAffineTransform(
      BinaryMatrix(
        [BigInt.from(3), BigInt.from(6), BigInt.from(5)],
        columnCount: 3,
      ),
      offset: BigInt.from(2),
    );
    final second = BinaryAffineTransform(
      BinaryMatrix(
        [BigInt.from(6), BigInt.from(1), BigInt.from(3)],
        columnCount: 3,
      ),
      offset: BigInt.from(5),
    );

    for (var input = 0; input < 8; input++) {
      final packedInput = BigInt.from(input);
      final expected = second.apply(first.apply(packedInput));
      expect(second.compose(first).apply(packedInput), expected);
      expect(first.then(second).apply(packedInput), expected);
    }
  });

  test('identity, powers, and concatenation match repeated evaluation', () {
    final transform = BinaryAffineTransform(
      BinaryMatrix(
        [BigInt.from(4), BigInt.one, BigInt.from(2)],
        columnCount: 3,
      ),
      offset: BigInt.one,
    );
    final upper = BinaryAffineTransform(
      BinaryMatrix([BigInt.from(7)], columnCount: 3),
      offset: BigInt.one,
    );

    for (var input = 0; input < 8; input++) {
      final packedInput = BigInt.from(input);
      var repeated = packedInput;
      for (var step = 0; step < 11; step++) {
        expect(transform.pow(step).apply(packedInput), repeated);
        repeated = transform.apply(repeated);
      }

      expect(
        transform.concatenate(upper).apply(packedInput),
        transform.apply(packedInput) | (upper.apply(packedInput) << 3),
      );
    }
  });

  test('recurrence composes consecutive constant inputs', () {
    final recurrence = BinaryLinearRecurrenceDescriptor(
      stateMatrix: BinaryMatrix(
        [BigInt.from(4), BigInt.one, BigInt.from(2)],
        columnCount: 3,
      ),
      inputMatrix: BinaryMatrix(
        [BigInt.one, BigInt.from(2), BigInt.from(3)],
        columnCount: 2,
      ),
      offset: BigInt.one,
    );
    final inputs = [
      BigInt.from(1),
      BigInt.from(3),
      BigInt.zero,
      BigInt.from(2)
    ];

    for (var state = 0; state < 8; state++) {
      var repeated = BigInt.from(state);
      for (final input in inputs) {
        repeated = recurrence.advance(repeated, input: input);
      }
      expect(recurrence.advanceAll(BigInt.from(state), inputs), repeated);
      expect(recurrence.transitionForInputs(inputs).apply(BigInt.from(state)),
          repeated);
    }
  });

  test('autonomous recurrence rejects non-zero input', () {
    final recurrence = BinaryLinearRecurrenceDescriptor(
      stateMatrix: BinaryMatrix.identity(3),
    );

    expect(recurrence.inputWidth, 0);
    expect(recurrence.advance(BigInt.from(5)), BigInt.from(5));
    expect(
      () => recurrence.advance(BigInt.zero, input: BigInt.one),
      throwsA(isA<RohdHclException>()),
    );
  });

  test('rejects incompatible affine and recurrence dimensions', () {
    final twoBit = BinaryAffineTransform(BinaryMatrix.identity(2));
    final threeBit = BinaryAffineTransform(BinaryMatrix.identity(3));

    expect(
      () => twoBit.compose(threeBit),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => twoBit.concatenate(threeBit),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => BinaryAffineTransform(
        BinaryMatrix.identity(2),
        offset: BigInt.from(4),
      ),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => BinaryLinearRecurrenceDescriptor(
        stateMatrix: BinaryMatrix(
          [BigInt.one, BigInt.from(2)],
          columnCount: 3,
        ),
      ),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => BinaryLinearRecurrenceDescriptor(
        stateMatrix: BinaryMatrix.identity(3),
        inputMatrix: BinaryMatrix(
          [BigInt.one, BigInt.one],
          columnCount: 1,
        ),
      ),
      throwsA(isA<RohdHclException>()),
    );
  });
}
