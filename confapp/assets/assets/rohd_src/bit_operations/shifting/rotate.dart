// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// rotate.dart
// Implementation of rotation for Logic and LogicValue.
//
// 2023 February 21
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/layout/permutation_descriptor.dart';
import 'package:rohd_hcl/src/dataflow/layout/static_permutation.dart';
import 'package:rohd_hcl/src/exceptions.dart';
import 'package:rohd_hcl/src/static_or_runtime_control.dart';

/// A direction for something to rotate.
/// {@category Bit Operations}
enum RotateDirection {
  /// Rotate to the left.
  left,

  /// Rotate to the right.
  right
}

/// Rotates a [Logic] to the specified direction.
/// {@category Bit Operations}
abstract class _Rotate extends Module {
  /// The maximum amount that this [_Rotate] should support in rotation.
  final int maxAmount;

  /// The [_direction] that this [_Rotate] should rotate.
  final RotateDirection _direction;

  /// The [rotated] result.
  Logic get rotated => output('rotated');

  /// Constructs a [Module] that rotates [original] to the specified
  /// [_direction] by [rotateAmount], up to [maxAmount].
  ///
  /// If no [maxAmount] is provided, it will default to the `width` of
  /// [original].  The [maxAmount] will be not be larger than what could be
  /// represented by the maximum value of [rotateAmount].
  _Rotate(this._direction, Logic original, Logic rotateAmount,
      {int? maxAmount,
      super.name = 'rotate',
      super.reserveName,
      super.reserveDefinitionName,
      String? definitionName})
      : maxAmount = min(maxAmount ?? original.width,
            pow(2, rotateAmount.width).toInt() - 1),
        super(
            definitionName: definitionName ??
                'Rotate_${_direction.name}_W${original.width}') {
    original = addInput('original', original, width: original.width);
    rotateAmount =
        addInput('rotate_amount', rotateAmount, width: rotateAmount.width);

    addOutput('rotated', width: original.width);

    Combinational([
      Case(rotateAmount, conditionalType: ConditionalType.unique, [
        for (var i = 1; i <= this.maxAmount; i++)
          CaseItem(
            Const(i, width: rotateAmount.width),
            [rotated < _RotateFixed._rotateBy(i, original, _direction)],
          )
      ], defaultItem: [
        rotated < original,
      ])
    ]);
  }
}

/// Rotates a [Logic] to the left.
/// {@category Bit Operations}
class RotateLeft extends _Rotate {
  /// Constructs a [Module] to perform rotation to the left.
  ///
  /// Conditionally rotates by different amounts based on the value of
  /// [rotateAmount]. The [maxAmount] is the largest value for which this
  /// rotation should support, which could be greater than the `width`
  /// of [rotateAmount].
  ///
  /// If no [maxAmount] is provided, it will default to the `width` of
  /// [original].  The [maxAmount] will be not be larger than what could be
  /// represented by the maximum value of [rotateAmount].
  RotateLeft(Logic original, Logic rotateAmount,
      {super.maxAmount,
      super.name,
      super.reserveName,
      super.reserveDefinitionName,
      String? definitionName})
      : super(
            definitionName: definitionName ?? 'RotateLeft_W${original.width}',
            RotateDirection.left,
            original,
            rotateAmount);
}

/// Rotates a [Logic] to the right.
///
/// [Schematic](https://intel.github.io/rohd-hcl/RotateRight.html)
/// {@category Bit Operations}
class RotateRight extends _Rotate {
  /// Constructs a [Module] to perform rotation to the right.
  ///
  /// Conditionally rotates by different amounts based on the value of
  /// [rotateAmount]. The [maxAmount] is the largest value for which this
  /// rotation should support, which could be greater than the `width`
  /// of [rotateAmount].
  ///
  /// If no [maxAmount] is provided, it will default to the `width` of
  /// [original].  The [maxAmount] will be not be larger than what could be
  /// represented by the maximum value of [rotateAmount].
  RotateRight(Logic original, Logic rotateAmount,
      {super.maxAmount,
      super.name,
      super.reserveName,
      super.reserveDefinitionName,
      String? definitionName})
      : super(
            definitionName: definitionName ?? 'RotateRight_W${original.width}',
            RotateDirection.right,
            original,
            rotateAmount);
}

/// Rotates by a fixed amount.
/// {@category Bit Operations}
class _RotateFixed extends Module {
  /// The [_direction] that this [_Rotate] should rotate.
  final RotateDirection _direction;

  /// The [rotated] result.
  Logic get rotated => output('rotated');

  final int rotateAmount;

  /// Rotates [original] by [rotateAmount] to the [_direction].
  _RotateFixed(this._direction, Logic original, this.rotateAmount,
      {super.name = 'rotate_fixed',
      super.reserveName,
      super.reserveDefinitionName,
      String? definitionName})
      : super(
            definitionName: definitionName ??
                'RotateFixed_${_direction.name}_'
                    'by_$rotateAmount') {
    original = addInput('original', original, width: original.width);
    addOutput('rotated', width: original.width);

    rotated <= _rotateBy(rotateAmount, original, _direction);
  }

  /// Rotates [original] by [rotateAmount] in the specified [direction].
  static Logic _rotateBy(
      int rotateAmount, Logic original, RotateDirection direction) {
    final normalizedAmount = rotateAmount % original.width;
    final descriptor = direction == RotateDirection.left
        ? PermutationDescriptor.rotateLeft(original.width, normalizedAmount)
        : PermutationDescriptor.rotateRight(original.width, normalizedAmount);
    return StaticPermutation(
      original,
      descriptor: descriptor,
      name: 'rotate_wiring',
    ).result;
  }
}

/// Rotates left by a fixed amount.
/// {@category Bit Operations}
class RotateLeftFixed extends _RotateFixed {
  /// Rotates [original] by [rotateAmount] to the left.
  RotateLeftFixed(Logic original, int rotateAmount,
      {super.name,
      super.reserveName,
      super.reserveDefinitionName,
      String? definitionName})
      : super(
            definitionName:
                definitionName ?? 'RotateLeftFixed_W${original.width}',
            RotateDirection.left,
            original,
            rotateAmount);
}

/// Rotates right by a fixed amount.
/// {@category Bit Operations}
class RotateRightFixed extends _RotateFixed {
  /// Rotates [original] by [rotateAmount] to the right.
  RotateRightFixed(Logic original, int rotateAmount,
      {super.name,
      super.reserveName,
      super.reserveDefinitionName,
      String? definitionName})
      : super(
            definitionName:
                definitionName ?? 'RotateRightFixed_W${original.width}',
            RotateDirection.right,
            original,
            rotateAmount);
}

/// Adds rotation functions to [Logic].
/// {@category Bit Operations}
extension RotateLogic on Logic {
  /// Returns a [Logic] rotated [direction] by [rotateAmount].
  ///
  /// If [rotateAmount] is an [int], a fixed swizzle is generated.
  ///
  /// If [rotateAmount] is another [Logic], a [_Rotate] is created to
  /// conditionally rotate by different amounts based on the value of
  /// [rotateAmount]. The [maxAmount] is the largest value for which
  /// this rotation should support, which could be greater than the `width`
  /// of [rotateAmount].
  ///
  /// If no [maxAmount] is provided, it will default to the `width` of
  /// `this`.  The [maxAmount] will be not be larger than what could be
  /// represented by the maximum value of [rotateAmount].
  Logic _rotate(dynamic rotateAmount,
      {required RotateDirection direction, int? maxAmount}) {
    if (rotateAmount == null) {
      throw RohdHclException('Unknown type for amount: Null');
    }
    final amount = rotateAmount is StaticOrRuntimeControl<int>
        ? rotateAmount
        : StaticOrRuntimeControl<int>.ofDynamic(
            rotateAmount,
            name: rotateAmount is Logic ? rotateAmount.name : 'rotate_amount',
            defaultValue: 0,
            convertStatic: (value) {
              if (value is! int) {
                throw RohdHclException(
                    'Unknown type for amount: ${value.runtimeType}');
              }
              return value;
            },
          );

    if (!amount.isRuntime) {
      if (!(maxAmount == null || amount.staticConfig <= maxAmount)) {
        throw RohdHclException(
            'If `maxAmount` is provided with an integer `amount`,'
            ' it should meet the restriction.');
      }

      return direction == RotateDirection.left
          ? RotateLeftFixed(this, amount.staticConfig).rotated
          : RotateRightFixed(this, amount.staticConfig).rotated;
    }

    return direction == RotateDirection.left
        ? RotateLeft(this, amount.runtimeConfig!, maxAmount: maxAmount).rotated
        : RotateRight(this, amount.runtimeConfig!, maxAmount: maxAmount)
            .rotated;
  }

  /// Returns a [Logic] rotated left by [rotateAmount].
  ///
  /// If [rotateAmount] is an [int], a fixed swizzle is generated.
  ///
  /// If [rotateAmount] is another [Logic], a [RotateLeft] is created to
  /// conditionally rotate by different amounts based on the value of
  /// [rotateAmount]. The [maxAmount] is the largest value for which this
  /// rotation should support, which could be greater than the `width` of
  /// [rotateAmount].
  ///
  /// If no [maxAmount] is provided, it will default to the `width` of
  /// `this`.  The [maxAmount] will be not be larger than what could be
  /// represented by the maximum value of [rotateAmount].
  Logic rotateLeft(dynamic rotateAmount, {int? maxAmount}) =>
      _rotate(rotateAmount,
          maxAmount: maxAmount, direction: RotateDirection.left);

  /// Returns a [Logic] rotated right by [rotateAmount].
  ///
  /// If [rotateAmount] is an [int], a fixed swizzle is generated.
  ///
  /// If [rotateAmount] is another [Logic], a [RotateRight] is created to
  /// conditionally rotate by different amounts based on the value of
  /// [rotateAmount]. The [maxAmount] is the largest value for which this
  /// rotation should support, which could be greater than the `width` of
  /// [rotateAmount].
  ///
  /// If no [maxAmount] is provided, it will default to the `width` of
  /// `this`.  The [maxAmount] will be not be larger than what could be
  /// represented by the maximum value of [rotateAmount].
  Logic rotateRight(dynamic rotateAmount, {int? maxAmount}) =>
      _rotate(rotateAmount,
          maxAmount: maxAmount, direction: RotateDirection.right);
}

/// Adds rotation functions to [LogicValue].
/// {@category Bit Operations}
extension RotateLogicValue on LogicValue {
  /// Rotates this value by [rotateAmount] in the specified [direction].
  LogicValue _rotate(int rotateAmount, {required RotateDirection direction}) {
    final split = direction == RotateDirection.left
        ? width - rotateAmount % width
        : rotateAmount % width;

    if (rotateAmount % width == 0) {
      return this;
    }

    return [
      getRange(0, split),
      getRange(split),
    ].concat();
  }

  /// Rotates this value by [rotateAmount] to the left.
  LogicValue rotateLeft(int rotateAmount) =>
      _rotate(rotateAmount, direction: RotateDirection.left);

  /// Rotates this value by [rotateAmount] to the right.
  LogicValue rotateRight(int rotateAmount) =>
      _rotate(rotateAmount, direction: RotateDirection.right);
}
