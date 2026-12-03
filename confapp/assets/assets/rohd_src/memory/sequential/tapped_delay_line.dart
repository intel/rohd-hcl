// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tapped_delay_line.dart
// Selected outputs from a reusable shift-register delay line.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A shift-register delay line exposing selected sample delays.
///
/// Delay zero is the current input value. Delay `n` greater than zero is the
/// value captured `n` enabled clock edges earlier. [tapDelays] preserves the
/// requested ordering and must contain unique, non-negative values.
///
/// Delay zero remains live when [ShiftRegister]'s enable is low or reset is
/// asserted; only stored delays hold or reset. Sample all taps on enabled
/// cycles when they must represent one coherent input cadence.
///
/// Enable, reset, asynchronous reset, and per-stage reset values follow
/// [ShiftRegister]. A per-stage reset-value list corresponds to every storage
/// stage through the maximum requested delay, not only the exposed taps.
/// Taps preserve the declared payload schema of `dataIn`.
/// {@category Memory}
class TappedDelayLine<T extends Logic> extends ShiftRegister<T> {
  /// The delays exposed by [taps], in output order.
  final List<int> tapDelays;

  /// The selected delayed values in the same order as [tapDelays].
  late final List<T> taps = UnmodifiableListView([
    for (final delay in tapDelays) output(_tapName(delay)) as T,
  ]);

  /// Creates a delay line exposing [tapDelays].
  TappedDelayLine(
    super.dataIn, {
    required super.clk,
    required List<int> tapDelays,
    super.enable,
    super.reset,
    super.asyncReset = false,
    super.resetValue,
    super.dataName = 'data',
    String? name,
    super.reserveName,
    super.reserveDefinitionName,
    String? definitionName,
  })  : tapDelays =
            UnmodifiableListView(_validateTapDelays(tapDelays, 'tapDelays')),
        super(
          depth: _maximumDelay(tapDelays),
          name: name ?? '${dataName}_tapped_delay_line',
          definitionName: definitionName ??
              schemaQualifiedDefinitionName('TappedDelayLine_', [dataIn],
                  suffix: '_T${_tapSuffix(tapDelays)}'),
        ) {
    for (final delay in this.tapDelays) {
      final source =
          delay == 0 ? input('${dataName}_in') as T : stages[delay - 1];
      addTypedPayloadOutput<T>(this, _tapName(delay), source) <= source;
    }
  }

  /// Returns the exposed tap at [delay].
  ///
  /// Throws an [ArgumentError] when [delay] is not in [tapDelays].
  T tap(int delay) {
    final index = tapDelays.indexOf(delay);
    if (index < 0) {
      throw ArgumentError.value(
          delay, 'delay', 'Must identify an exposed tap delay.');
    }
    return taps[index];
  }

  static String _tapName(int delay) => 'tap_$delay';

  static List<int> _validateTapDelays(List<int> delays, String argumentName) {
    if (delays.isEmpty) {
      throw RohdHclException('$argumentName must contain at least one delay.');
    }
    if (delays.any((delay) => delay < 0)) {
      throw RohdHclException('$argumentName must not contain negative delays.');
    }
    if (delays.toSet().length != delays.length) {
      throw RohdHclException('$argumentName must contain unique delays.');
    }
    return List<int>.unmodifiable(delays);
  }

  static int _maximumDelay(List<int> delays) =>
      _validateTapDelays(delays, 'tapDelays').reduce(max);

  static String _tapSuffix(List<int> delays) =>
      _validateTapDelays(delays, 'tapDelays').join('_');
}
