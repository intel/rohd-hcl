// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// layout_test.dart
// Tests for static permutation, reshape, and transpose foundations.
//
// 2026 September 22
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

  test('validates and applies permutation mappings', () {
    final descriptor = PermutationDescriptor(const [2, 0, 3, 1]);

    expect(descriptor.apply(['a', 'b', 'c', 'd']), ['c', 'a', 'd', 'b']);
    expect(descriptor.isIdentity, isFalse);
    expect(PermutationDescriptor.identity(4).isIdentity, isTrue);
    expect(
      descriptor.configurationSignature,
      PermutationDescriptor(const [2, 0, 3, 1]).configurationSignature,
    );
    expect(
      descriptor.configurationSignature,
      isNot(PermutationDescriptor(const [2, 1, 3, 0]).configurationSignature),
    );
    expect(
      () => PermutationDescriptor(const []),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => PermutationDescriptor(const [0, 0]),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => PermutationDescriptor(const [0, 2]),
      throwsA(isA<RohdHclException>()),
    );
  });

  test('inverse and composition restore permutations through length five', () {
    for (var length = 1; length <= 5; length++) {
      for (final mapping in _permutations(length)) {
        final descriptor = PermutationDescriptor(mapping);
        final inverse = descriptor.inverse();
        final elements = List<int>.generate(length, (index) => index);

        expect(inverse.apply(descriptor.apply(elements)), elements);
        expect(descriptor.compose(inverse).isIdentity, isTrue);
        expect(inverse.compose(descriptor).isIdentity, isTrue);
      }
    }
  });

  test('rotation mappings match existing rotate conventions', () {
    final elements = [0, 1, 2, 3, 4];

    expect(
      PermutationDescriptor.rotateLeft(5, 2).apply(elements),
      [3, 4, 0, 1, 2],
    );
    expect(
      PermutationDescriptor.rotateRight(5, 2).apply(elements),
      [2, 3, 4, 0, 1],
    );
    expect(
      PermutationDescriptor.rotateLeft(5, 7),
      PermutationDescriptor.rotateLeft(5, 2),
    );
    expect(
      () => PermutationDescriptor.rotateRight(4, -1),
      throwsA(isA<RohdHclException>()),
    );
  });

  test('row-major shapes flatten and unflatten every index', () {
    final shape = LayoutShape(const [2, 3, 4]);

    expect(shape.rank, 3);
    expect(shape.elementCount, 24);
    for (var index = 0; index < shape.elementCount; index++) {
      expect(shape.flatten(shape.unflatten(index)), index);
    }
    expect(() => shape.flatten([0, 0]), throwsA(isA<RohdHclException>()));
    expect(() => shape.flatten([0, 3, 0]), throwsA(isA<RohdHclException>()));
    expect(() => shape.unflatten(24), throwsA(isA<RohdHclException>()));
  });

  test('reshape preserves linear row-major order', () {
    final descriptor = ReshapeDescriptor(
      inputShape: LayoutShape(const [2, 3, 4]),
      outputShape: LayoutShape(const [4, 6]),
    );

    expect(descriptor.elementCount, 24);
    expect(descriptor.permutation.isIdentity, isTrue);
    expect(descriptor.inputToOutput([1, 2, 3]), [3, 5]);
    expect(descriptor.outputToInput([3, 5]), [1, 2, 3]);
    expect(
      () => ReshapeDescriptor(
        inputShape: LayoutShape(const [2, 3]),
        outputShape: LayoutShape(const [5]),
      ),
      throwsA(isA<RohdHclException>()),
    );
  });

  test('matrix and multidimensional transpose map row-major elements', () {
    final matrix = TransposeDescriptor.matrix(rows: 2, columns: 3);
    expect(matrix.outputShape, LayoutShape(const [3, 2]));
    expect(matrix.permutation.sourceIndices, [0, 3, 1, 4, 2, 5]);

    final tensor = TransposeDescriptor(
      inputShape: LayoutShape(const [2, 3, 4]),
      axisOrder: const [1, 2, 0],
    );
    expect(tensor.outputShape, LayoutShape(const [3, 4, 2]));
    expect(tensor.permutation.length, 24);
    expect(
      tensor.permutation.inverse().compose(tensor.permutation).isIdentity,
      isTrue,
    );
  });

  test('static bit permutation matches descriptor in functional and RTL',
      () async {
    final descriptor = PermutationDescriptor(const [4, 1, 3, 0, 2]);
    final dut = StaticPermutation(
      Logic(width: descriptor.length),
      descriptor: descriptor,
    );
    await dut.build();

    final vectors = [
      for (var value = 0; value < 1 << descriptor.length; value++)
        Vector({
          'data_in': value,
        }, {
          'result': descriptor.applyPacked(BigInt.from(value)),
        }),
    ];

    await SimCompare.checkFunctionalVector(dut, vectors);
    checkIverilogVector(dut, vectors);
  });

  test('packed-element transpose matches descriptor and RTL', () async {
    const elementWidth = 3;
    final descriptor =
        TransposeDescriptor.matrix(rows: 2, columns: 3).permutation;
    final dut = StaticPermutation(
      Logic(width: descriptor.length * elementWidth),
      descriptor: descriptor,
      elementWidth: elementWidth,
    );
    await dut.build();

    final values = [
      BigInt.parse('000001010011100101', radix: 2),
      BigInt.parse('111000101010001100', radix: 2),
      BigInt.zero,
      (BigInt.one << (descriptor.length * elementWidth)) - BigInt.one,
    ];
    final vectors = [
      for (final value in values)
        Vector({
          'data_in': value,
        }, {
          'result': descriptor.applyPacked(value, elementWidth: elementWidth),
        }),
    ];

    await SimCompare.checkFunctionalVector(dut, vectors);
    checkIverilogVector(dut, vectors);
  });

  test('static and runtime permutation controls select wiring or bypass',
      () async {
    final descriptor = PermutationDescriptor.reverse(4);
    final bypassed = StaticPermutation(
      Logic(width: 4),
      descriptor: descriptor,
      applyPermutation: false,
    );
    await bypassed.build();
    await SimCompare.checkFunctionalVector(bypassed, [
      Vector({'data_in': 0x3}, {'result': 0x3}),
      Vector({'data_in': 0xa}, {'result': 0xa}),
    ]);
    checkIverilogVector(bypassed, [
      Vector({'data_in': 0x3}, {'result': 0x3}),
      Vector({'data_in': 0xa}, {'result': 0xa}),
    ]);
    await Simulator.reset();

    final controlled = StaticPermutation(
      Logic(width: 4),
      descriptor: descriptor,
      applyPermutation: StaticOrRuntimeParameter(
        name: 'apply_permutation',
        runtimeConfig: Logic(name: 'apply_permutation'),
      ),
    );
    await controlled.build();
    final vectors = [
      Vector({'data_in': 0x3, 'apply_permutation': 0}, {'result': 0x3}),
      Vector({'data_in': 0x3, 'apply_permutation': 1}, {'result': 0xc}),
    ];
    await SimCompare.checkFunctionalVector(controlled, vectors);
    checkIverilogVector(controlled, vectors);
  });

  test('static permutation validates widths', () {
    final descriptor = PermutationDescriptor.reverse(4);
    expect(
      () => StaticPermutation(Logic(width: 3), descriptor: descriptor),
      throwsA(isA<PortWidthMismatchException>()),
    );
    expect(
      () => StaticPermutation(
        Logic(width: 4),
        descriptor: descriptor,
        elementWidth: 0,
      ),
      throwsA(isA<RohdHclException>()),
    );
  });

  test('fixed rotators compose static permutation hardware', () async {
    final left = RotateLeftFixed(Logic(width: 8), 3);
    final right = RotateRightFixed(Logic(width: 8), 3);
    await left.build();
    await right.build();

    expect(left.subModules.whereType<StaticPermutation>(), hasLength(1));
    expect(right.subModules.whereType<StaticPermutation>(), hasLength(1));
  });
}

Iterable<List<int>> _permutations(int length) =>
    _permutationsOf(List<int>.generate(length, (index) => index));

Iterable<List<int>> _permutationsOf(List<int> values) sync* {
  if (values.length <= 1) {
    yield List<int>.of(values);
    return;
  }
  for (var index = 0; index < values.length; index++) {
    final remaining = List<int>.of(values)..removeAt(index);
    for (final suffix in _permutationsOf(remaining)) {
      yield [values[index], ...suffix];
    }
  }
}
