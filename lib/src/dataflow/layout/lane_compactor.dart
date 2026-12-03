// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// lane_compactor.dart
// Protocol-neutral stable lane compaction.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/lane_payloads.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/utils.dart';

/// Combinationally compacts sparse typed lanes in stable order.
///
/// Every asserted input mask bit selects the corresponding input lane.
/// Selected lanes retain their relative order and move toward index zero in
/// [compactedLanes]. Unused output lanes are zero. The output
/// count and consumed mask are produced without any transport or scheduling
/// semantics.
/// {@category Dataflow}
class LaneCompactor<LogicType extends Logic> extends Module {
  /// Sparse lane input port.
  late final MaskedLanes<LogicType> maskedLanes;

  /// Dense combinational output port.
  late final CompactedLanes<LogicType> compactedLanes;

  /// Number of physical input and output lanes.
  final int laneCount;

  /// Width used for [CompactedLanes.validCount].
  final int countWidth;

  /// Creates a protocol-neutral stable lane compactor.
  LaneCompactor({
    required MaskedLanes<LogicType> maskedLanes,
    required this.countWidth,
    String name = 'lane_compactor',
  })  : laneCount = maskedLanes.laneCount,
        super(
          definitionName: 'LaneCompactor_L${maskedLanes.laneCount}_'
              'W${maskedLanes.lanes.elementWidth}_C${countWidth}_'
              '${payloadShapeIdentity(maskedLanes.lanes)}',
          name: name,
        ) {
    if (countWidth < widthFor(laneCount + 1)) {
      throw ArgumentError.value(
        countWidth,
        'countWidth',
        'Must represent every valid lane count through $laneCount.',
      );
    }
    if (!rohdPayloadsCompatible(maskedLanes.lanes.arrayElements,
        ignoreConstantNames: true)) {
      throw ArgumentError('Input lanes must have compatible payloads.');
    }

    this.maskedLanes = addTypedInput('maskedLanes', maskedLanes);
    compactedLanes = addTypedPayloadOutput(
      this,
      'compactedLanes',
      CompactedLanes<LogicType>(
        this.maskedLanes.lanes.cloneTyped(name: '${name}_compacted_lanes'),
        countWidth: countWidth,
        name: '${name}_compacted',
      ),
    );

    final prefixCounts = <Logic>[];
    Logic runningCount = Const(0, width: countWidth);
    for (var inputLane = 0; inputLane < laneCount; inputLane++) {
      prefixCounts.add(runningCount);
      runningCount = (runningCount +
              this.maskedLanes.validMask[inputLane].zeroExtend(countWidth))
          .named('${name}_prefix_count_$inputLane');
    }

    for (var outputLane = 0; outputLane < laneCount; outputLane++) {
      Logic selected = Const(0, width: compactedLanes.lanes.elementWidth);
      for (var inputLane = laneCount - 1; inputLane >= 0; inputLane--) {
        final selectedInput = (this.maskedLanes.validMask[inputLane] &
                prefixCounts[inputLane].eq(outputLane))
            .named('${name}_select_${inputLane}_for_$outputLane');
        selected = mux(
          selectedInput,
          this.maskedLanes.lanes.arrayElements[inputLane],
          selected,
        ).named('${name}_compacted_${outputLane}_from_$inputLane');
      }
      compactedLanes.lanes.arrayElements[outputLane] <= selected;
    }
    compactedLanes.validCount <= runningCount;
    compactedLanes.consumedMask <= this.maskedLanes.validMask;
  }
}
