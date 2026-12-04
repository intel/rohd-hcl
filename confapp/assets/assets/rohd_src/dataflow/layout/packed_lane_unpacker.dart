// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// packed_lane_unpacker.dart
// Packed vector to typed lanes.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/layout/packed_lane_order.dart';
import 'package:rohd_hcl/src/dataflow/layout/permutation_descriptor.dart';
import 'package:rohd_hcl/src/dataflow/layout/static_permutation.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Splits a packed vector into a one-dimensional typed lane array.
/// {@category Dataflow}
class PackedLaneUnpacker<T extends Logic, V> extends Module {
  /// Number of output lanes.
  final int laneCount;

  /// Width of each output lane.
  final int laneWidth;

  /// Position of lane zero in the packed input.
  final PackedLaneOrder laneOrder;

  /// Unpacked lanes in logical lane order.
  late final TypedLogicArray<T, V> lanes;

  /// Creates a combinational packed-lane unpacker.
  PackedLaneUnpacker(
    Logic packed, {
    required TypedLogicArray<T, V> lanes,
    this.laneOrder = PackedLaneOrder.leastSignificantFirst,
    super.name = 'packed_lane_unpacker',
  })  : laneCount = lanes.arrayElements.length,
        laneWidth = lanes.elementWidth,
        super(
          definitionName: 'PackedLaneUnpacker_L${lanes.arrayElements.length}_'
              'W${lanes.elementWidth}_${laneOrder.name}_'
              '${payloadShapeIdentity(lanes)}',
        ) {
    if (lanes.dimensions.length != 1 || laneCount < 1 || laneWidth < 1) {
      throw ArgumentError('Output lanes must be a non-empty 1-D typed array.');
    }
    if (packed.width != laneCount * laneWidth) {
      throw PortWidthMismatchException(packed, laneCount * laneWidth);
    }
    packed = addInput('packedData', packed, width: packed.width);
    this.lanes = addTypedPayloadOutput(this, 'lanes', lanes);
    final permutation = StaticPermutation(
      packed,
      descriptor: laneOrder == PackedLaneOrder.leastSignificantFirst
          ? PermutationDescriptor.identity(laneCount)
          : PermutationDescriptor.reverse(laneCount),
      elementWidth: laneWidth,
      name: '${name}_permutation',
    );
    for (var lane = 0; lane < laneCount; lane++) {
      this.lanes.arrayElements[lane] <=
          permutation.result.slice(
            (lane + 1) * laneWidth - 1,
            lane * laneWidth,
          );
    }
  }
}
