// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// masked_lane_result.dart
// Implementation of Masked Lane Result.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

/// Packed execution data accompanied by one write-enable bit per lane.
///
/// Consumers may preserve inactive destination lanes or translate [laneMask]
/// into byte or element write enables without interpreting the operation that
/// produced the result.
/// {@category Flow Control}
class MaskedLaneResult extends LogicStructure {
  /// Packed lane data, with lane zero in the least-significant slice.
  Logic get data => elements[0];

  /// One write-enable bit per lane.
  Logic get laneMask => elements[1];

  /// Number of independently masked lanes.
  final int laneCount;

  /// Width of each lane in [data].
  final int laneWidth;

  /// Creates a packed masked-lane result.
  MaskedLaneResult({
    required this.laneCount,
    required this.laneWidth,
    String name = 'masked_lane_result',
  }) : super([
          Logic(name: 'data', width: laneCount * laneWidth),
          Logic(name: 'laneMask', width: laneCount),
        ], name: name) {
    if (laneCount < 1 || laneWidth < 1) {
      throw ArgumentError('Lane count and width must be positive.');
    }
  }

  MaskedLaneResult._clone(
    LogicStructure original,
    this.laneCount,
    this.laneWidth,
    String? name,
  ) : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name ?? original.name,
        );

  @override
  MaskedLaneResult clone({String? name}) =>
      MaskedLaneResult._clone(this, laneCount, laneWidth, name);
}
