// Copyright (C) 2024 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// int_optional_config_knob.dart
// A knob for holding a number or null.
//
// 2024 September 9

import 'package:rohd_hcl/rohd_hcl.dart';

/// A knob to store an [int] override or leave it unset.
class IntOptionalConfigKnob extends TextConfigKnob<int?> {
  /// Inclusive lower bound for explicit values, or `null` for no lower bound.
  final int? minValue;

  /// Supplies the current default when this knob is unset.
  final IntConfigKnob? inheritedKnob;

  /// Creates a new config knob with the specified initial [value].
  IntOptionalConfigKnob({
    required int? value,
    this.minValue,
    this.inheritedKnob,
  }) : super(value: value) {
    _validate(value);
  }

  /// The explicit value if set, otherwise the current inherited value.
  int? get effectiveValue => value ?? inheritedKnob?.value;

  void _validate(int? value) {
    final minimum = minValue;
    if (value != null && minimum != null && value < minimum) {
      throw ArgumentError.value(value, 'value', 'Must be at least $minimum.');
    }
  }

  @override
  set value(int? value) {
    _validate(value);
    super.value = value;
  }

  @override
  Map<String, dynamic> toJson() => {
        'value': value == null
            ? null
            : value! > 255
                ? '0x${value!.toRadixString(16)}'
                : value
      };

  @override
  String get valueString => value == null
      ? ''
      : value! > 255
          ? '0x${value!.toRadixString(16)}'
          : value.toString();

  @override
  bool get allowEmpty => true;

  @override
  void loadJson(Map<String, dynamic> decodedJson) {
    final val = decodedJson['value'];
    if (val == null) {
      value = null;
    } else if (val is String) {
      if (val.isEmpty) {
        value = null;
      } else {
        value = int.parse(val);
      }
    } else {
      value = val as int;
    }
  }

  @override
  void setValueFromString(String valueString) {
    if (valueString.isEmpty) {
      value = null;
    } else {
      value = int.parse(valueString);
    }
  }
}
