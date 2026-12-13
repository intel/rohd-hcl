// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// selectable_permutation_test.dart
// Tests for Selectable Permutation.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('selects byte and word layouts from one packed input at runtime',
      () async {
    final data = Logic(width: 32);
    final selector = Logic(width: 2);
    final variants = [
      LayoutPermutationVariant(
        identity: 'reverseBytes',
        descriptor: PermutationDescriptor.reverse(4),
        elementWidth: 8,
      ),
      LayoutPermutationVariant(
        identity: 'reverseWords',
        descriptor: PermutationDescriptor.reverse(2),
        elementWidth: 16,
      ),
      LayoutPermutationVariant(
        identity: 'reverseNibbles',
        descriptor: PermutationDescriptor.reverse(8),
        elementWidth: 4,
      ),
    ];
    final dut = SelectablePermutation(
      data,
      variants: variants,
      selection: StaticOrRuntimeControl<int>(
        name: 'layoutSelect',
        staticConfig: 0,
        runtimeConfig: selector,
      ),
    );
    await dut.build();
    unawaited(Simulator.run());

    const value = 0x11223344;
    data.inject(value);
    selector.inject(0);
    await Simulator.tick();
    expect(
      dut.result.value.toBigInt(),
      variants[0].descriptor.applyPacked(
            BigInt.from(value),
            elementWidth: variants[0].elementWidth,
          ),
    );
    expect(dut.selectionValid.value, LogicValue.one);

    selector.inject(1);
    await Simulator.tick();
    expect(
      dut.result.value.toBigInt(),
      variants[1].descriptor.applyPacked(
            BigInt.from(value),
            elementWidth: variants[1].elementWidth,
          ),
    );

    selector.inject(2);
    await Simulator.tick();
    expect(
      dut.result.value.toBigInt(),
      variants[2].descriptor.applyPacked(
            BigInt.from(value),
            elementWidth: variants[2].elementWidth,
          ),
    );

    selector.inject(3);
    await Simulator.tick();
    expect(dut.selectionValid.value, LogicValue.zero);
    expect(dut.result.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('static variant selection exposes only the selected packed input',
      () async {
    final inputs = [Logic(width: 32), Logic(width: 32)];
    final dut = SelectablePermutation.fromVariantInputs(
      inputs: inputs,
      variants: [
        LayoutPermutationVariant(
          identity: 'bytes',
          descriptor: PermutationDescriptor.identity(4),
          elementWidth: 8,
        ),
        LayoutPermutationVariant(
          identity: 'words',
          descriptor: PermutationDescriptor.reverse(2),
          elementWidth: 16,
        ),
      ],
      selection: 1,
    );
    await dut.build();

    expect(dut.inputs, isNot(contains('dataIn_0')));
    expect(dut.inputs, contains('dataIn_1'));
    expect(dut.selectionValid.value, isNot(LogicValue.zero));
  });

  test('runtime selection chooses separately prepared format inputs', () async {
    final inputs = [Logic(width: 16), Logic(width: 16)];
    final selector = Logic();
    final dut = SelectablePermutation.fromVariantInputs(
      inputs: inputs,
      variants: [
        LayoutPermutationVariant(
          identity: 'byteSource',
          descriptor: PermutationDescriptor.identity(2),
          elementWidth: 8,
        ),
        LayoutPermutationVariant(
          identity: 'nibbleSource',
          descriptor: PermutationDescriptor.reverse(4),
          elementWidth: 4,
        ),
      ],
      selection: selector,
    );
    await dut.build();
    unawaited(Simulator.run());
    inputs[0].inject(0x1234);
    inputs[1].inject(0xabcd);

    selector.inject(0);
    await Simulator.tick();
    expect(dut.result.value.toInt(), 0x1234);
    selector.inject(1);
    await Simulator.tick();
    expect(dut.result.value.toInt(), 0xdcba);
    await Simulator.endSimulation();
  });

  test('selects structured typed permutations leaf by leaf', () async {
    final selector = Logic(width: 2);
    final input = TypedLogicArray<_Pair, LogicValue>(
      [4],
      _Pair.new,
      name: 'pairs',
    );
    final outputPrototype = TypedLogicArray<_Pair, LogicValue>(
      [2, 2],
      _Pair.new,
      name: 'pairMatrix',
    );
    final dut = TypedSelectablePermutation<_Pair, LogicValue>(
      input,
      outputPrototype: outputPrototype,
      descriptors: [
        PermutationDescriptor.identity(4),
        PermutationDescriptor.reverse(4),
      ],
      selection: StaticOrRuntimeControl<int>(
        name: 'pairLayout',
        staticConfig: 0,
        runtimeConfig: selector,
      ),
    );
    await dut.build();
    unawaited(Simulator.run());
    for (var index = 0; index < 4; index++) {
      input.arrayElements[index]
        ..high.inject(index + 1)
        ..low.inject(index + 9);
    }

    selector.inject(1);
    await Simulator.tick();
    expect(
      dut.result.arrayElements.map((element) => element.high.value.toInt()),
      [4, 3, 2, 1],
    );
    expect(
      dut.result.arrayElements.map((element) => element.low.value.toInt()),
      [12, 11, 10, 9],
    );
    expect(dut.selectionValid.value, LogicValue.one);

    selector.inject(3);
    await Simulator.tick();
    expect(dut.selectionValid.value, LogicValue.zero);
    for (final element in dut.result.arrayElements) {
      expect(element.value.toInt(), 0);
    }
    await Simulator.endSimulation();
  });
}

class _Pair extends LogicStructure {
  Logic get high => elements[0];

  Logic get low => elements[1];

  _Pair({String? name})
      : super(
          [
            Logic(name: 'high', width: 4),
            Logic(name: 'low', width: 4),
          ],
          name: name ?? 'pair',
        );

  _Pair._clone(LogicStructure original, {String? name})
      : super(
          original.elements
              .map((element) => element.clone(name: element.name))
              .toList(),
          name: name ?? original.name,
        );

  @override
  _Pair clone({String? name}) => _Pair._clone(this, name: name);
}
