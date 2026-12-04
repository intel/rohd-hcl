// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// protected_memory_write_merger.dart
// Implementation of Protected Memory Write Merger.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Combinationally merges a masked logical word for protected RMW flows.
///
/// The mask selects complete logical lanes. Encoding and decoding remain
/// outside this primitive, allowing it to be reused with any lane codec.
class ProtectedMemoryWriteMerger<T extends Logic> extends Module {
  /// Merged logical word.
  late final T result;

  /// Creates a lane-granular masked merge.
  ProtectedMemoryWriteMerger({
    required T oldData,
    required T newData,
    required Logic laneMask,
    required int laneWidth,
    super.name = 'protected_memory_write_merger',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'ProtectedMemoryWriteMerger_W${oldData.width}_L${laneWidth}_',
            [oldData, newData],
          ),
        ) {
    if (!rohdPayloadsCompatible([oldData, newData], allowRenamedClones: true) ||
        laneWidth < 1 ||
        oldData.width % laneWidth != 0 ||
        laneMask.width != oldData.width ~/ laneWidth) {
      throw ArgumentError(
          'Data schemas must match and laneMask must select complete lanes.');
    }

    final oldInput = addTypedInput('oldData', oldData);
    final newInput = addTypedInput('newData', newData);
    final maskInput = addInput('laneMask', laneMask, width: laneMask.width);
    final mergedLanes = <Logic>[];
    for (var lane = 0; lane < laneMask.width; lane++) {
      final high = (lane + 1) * laneWidth - 1;
      final low = lane * laneWidth;
      mergedLanes.add(mux(maskInput[lane], newInput.packed.slice(high, low),
          oldInput.packed.slice(high, low)));
    }
    result = addTypedPayloadOutput(this, 'result', oldInput);
    connectPackedPayload(result, mergedLanes.rconcat());
  }
}
