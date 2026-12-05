// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// logic_value_evaluation.dart
// Helpers for evaluating hardware expressions inside software models.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

/// Interprets a one-bit [LogicValue] as a three-valued boolean.
extension LogicValueKnownBool on LogicValue {
  /// The boolean value, or `null` if this bit is `x` or `z`.
  bool? get knownBool => isValid ? toBool() : null;
}

/// Three-valued logic where `null` represents an unknown value.
extension ThreeValuedBool on bool? {
  /// AND that evaluates [other] only if this is not `false`.
  bool? and3(bool? Function() other) {
    if (this == false) {
      return false;
    }
    final otherValue = other();
    if (otherValue == false) {
      return false;
    }
    return this == null || otherValue == null ? null : true;
  }

  /// OR that evaluates [other] only if this is not `true`.
  bool? or3(bool? Function() other) {
    if (this ?? false) {
      return true;
    }
    final otherValue = other();
    if (otherValue ?? false) {
      return true;
    }
    return this == null || otherValue == null ? null : false;
  }
}

/// Evaluates a hardware expression of a structure against a stored value.
///
/// The expression is built once on a detached clone, so predicates such as a
/// status-ready getter are computed exactly as the hardware defines them.
class StructExpressionProbe<T extends LogicStructure> {
  final T _input;
  final Logic _output;
  LogicValue? _lastInput;

  /// Creates a probe evaluating [expression] on a clone of [prototype].
  StructExpressionProbe(T prototype, Logic Function(T clone) expression)
      : this._(prototype.clone(name: 'probe') as T, expression);

  StructExpressionProbe._(T clone, Logic Function(T) expression)
      : _input = clone,
        _output = expression(clone);

  /// The expression value when the structure holds [value].
  LogicValue evaluate(LogicValue value) {
    if (value != _lastInput) {
      _input.put(value);
      _lastInput = value;
    }
    return _output.value;
  }

  /// The expression as a three-valued boolean.
  bool? evaluateBool(LogicValue value) => evaluate(value).knownBool;
}
