// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// packed_lane_packer.dart
// Typed lanes to a packed vector.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/layout/packed_lane_order.dart';
import 'package:rohd_hcl/src/dataflow/layout/permutation_descriptor.dart';
import 'package:rohd_hcl/src/dataflow/layout/static_permutation.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Packs a one-dimensional typed lane array into one vector.
/// {@category Dataflow}
class PackedLanePacker<T extends Logic, V> extends Module {
  /// Number of input lanes.
  final int laneCount;

  /// Width of each input lane.
  final int laneWidth;

  /// Position of lane zero in the packed output.
  final PackedLaneOrder laneOrder;

  /// Packed output vector.
  Logic get packed => output('packedData');

  /// Input lanes owned by this module.
  late final TypedLogicArray<T, V> lanes;

  /// Creates a combinational typed-lane packer.
  PackedLanePacker(
    TypedLogicArray<T, V> lanes, {
    this.laneOrder = PackedLaneOrder.leastSignificantFirst,
    super.name = 'packed_lane_packer',
  })  : laneCount = lanes.arrayElements.length,
        laneWidth = lanes.elementWidth,
        super(
          definitionName: 'PackedLanePacker_L${lanes.arrayElements.length}_'
              'W${lanes.elementWidth}_${laneOrder.name}_'
              '${payloadShapeIdentity(lanes)}',
        ) {
    if (lanes.dimensions.length != 1 || lanes.arrayElements.isEmpty) {
      throw ArgumentError('Input lanes must be a non-empty 1-D typed array.');
    }
    this.lanes = addTypedInput('lanes', lanes);
    final permutation = StaticPermutation(
      this.lanes.packed,
      descriptor: laneOrder == PackedLaneOrder.leastSignificantFirst
          ? PermutationDescriptor.identity(laneCount)
          : PermutationDescriptor.reverse(laneCount),
      elementWidth: laneWidth,
      name: '${name}_permutation',
    );
    addOutput('packedData', width: this.lanes.width) <= permutation.result;
  }
}
