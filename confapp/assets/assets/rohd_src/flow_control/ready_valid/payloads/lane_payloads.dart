// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// lane_payloads.dart
// Protocol-neutral sparse and compacted lane payloads.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/utils.dart';

/// A typed lane vector accompanied by one validity bit per lane.
/// {@category Dataflow}
class MaskedLanes<LogicType extends Logic> extends LogicStructure {
  /// Input lanes in original order.
  TypedLogicArray<LogicType, LogicValue> get lanes =>
      elements[0] as TypedLogicArray<LogicType, LogicValue>;

  /// One bit per lane, with bit zero corresponding to lane zero.
  Logic get validMask => elements[1];

  /// Number of lanes in this payload.
  final int laneCount;

  /// Creates a masked lane payload.
  MaskedLanes(
    TypedLogicArray<LogicType, LogicValue> lanes,
    Logic validMask, {
    String? name,
  })  : laneCount = lanes.arrayElements.length,
        super([lanes, validMask], name: name ?? '${lanes.name}_masked') {
    if (lanes.dimensions.length != 1 || validMask.width != laneCount) {
      throw ArgumentError(
        'Lanes must be one-dimensional with one validity bit per lane.',
      );
    }
  }

  @override
  MaskedLanes<LogicType> clone({String? name}) => MaskedLanes<LogicType>(
        lanes.cloneTyped(),
        validMask.cloneTyped(),
        name: name ?? this.name,
      );
}

/// A stable-order dense lane vector and its number of valid leading lanes.
///
/// [validCount] describes payload lanes transferred by one schedule action.
/// It is not a credit balance and does not advertise storage capacity.
/// [consumedMask] records the sparse mask used to create this payload.
/// {@category Dataflow}
class CompactedLanes<LogicType extends Logic> extends LogicStructure {
  /// Valid lanes packed toward index zero, followed by zero-valued lanes.
  TypedLogicArray<LogicType, LogicValue> get lanes =>
      elements[0] as TypedLogicArray<LogicType, LogicValue>;

  /// Number of valid leading lanes.
  Logic get validCount => elements[1];

  /// Original-lane mask consumed to produce the packed lanes.
  Logic get consumedMask => elements[2];

  /// Number of physical lanes in this payload.
  final int laneCount;

  /// Width of [validCount].
  final int countWidth;

  /// Creates a compacted lane payload.
  CompactedLanes(
    TypedLogicArray<LogicType, LogicValue> lanes, {
    required this.countWidth,
    String? name,
  })  : laneCount = lanes.arrayElements.length,
        super(
          [
            lanes,
            Logic(name: 'validCount', width: countWidth),
            Logic(name: 'consumedMask', width: lanes.arrayElements.length),
          ],
          name: name ?? '${lanes.name}_compacted',
        ) {
    if (lanes.dimensions.length != 1 || countWidth < widthFor(laneCount + 1)) {
      throw ArgumentError(
        'Lanes must be one-dimensional and countWidth must represent every '
        'valid lane count.',
      );
    }
  }

  @override
  CompactedLanes<LogicType> clone({String? name}) => CompactedLanes<LogicType>(
        lanes.cloneTyped(),
        countWidth: countWidth,
        name: name ?? this.name,
      );
}
