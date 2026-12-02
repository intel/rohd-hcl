// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// sliding_window.dart
// Contiguous sample window built from a tapped delay line.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A newest-to-oldest contiguous window of the current and delayed samples.
///
/// [window] entry zero is the current input. Entry `n` contains the input from
/// `n` enabled clock edges earlier. Storage behavior follows [TappedDelayLine].
/// Entry zero remains live while enable is low, so consume the complete window
/// on enabled cycles when all entries must follow the same sample cadence.
/// {@category Memory}
class SlidingWindow<T extends Logic> extends TappedDelayLine<T> {
  /// The number of samples exposed in [window].
  final int windowLength;

  /// The samples ordered from the current value to the oldest value.
  List<T> get window => taps;

  /// Creates a contiguous sample window of [windowLength].
  SlidingWindow(
    super.dataIn, {
    required super.clk,
    required this.windowLength,
    super.enable,
    super.reset,
    super.asyncReset = false,
    super.resetValue,
    super.dataName = 'data',
    String? name,
    super.reserveName,
    super.reserveDefinitionName,
  }) : super(
          tapDelays: _windowDelays(windowLength),
          name: name ?? '${dataName}_sliding_window',
          definitionName: schemaQualifiedDefinitionName(
              'SlidingWindow_', [dataIn],
              suffix: '_L$windowLength'),
        );

  static List<int> _windowDelays(int windowLength) {
    if (windowLength <= 0) {
      throw RohdHclException('windowLength must be greater than zero.');
    }
    return List<int>.generate(windowLength, (index) => index);
  }
}
