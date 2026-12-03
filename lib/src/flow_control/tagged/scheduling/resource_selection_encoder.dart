// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// resource_selection_encoder.dart
// Protocol-neutral resource-selection encoding and diagnostics.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/utils.dart';

/// Encodes a resource-selection mask with lowest-index priority.
///
/// A zero mask encodes resource zero and reports [noMatch]. A multi-hit mask
/// selects its lowest set index and reports [multipleMatch]. The caller owns
/// the mask lifetime and any transport, validity, or scheduling policy.
/// {@category Flow Control}
class ResourceSelectionEncoder extends Module {
  /// Number of selectable resources.
  final int resourceCount;

  /// One selection bit per resource.
  late final Logic selectionMask;

  /// Encoded selected resource, with lowest-index priority.
  Logic get resource => output('resource');

  /// High whenever [selectionMask] contains at least one set bit.
  Logic get selected => output('selected');

  /// High when no resource is selected.
  Logic get noMatch => output('noMatch');

  /// High when more than one resource is selected.
  Logic get multipleMatch => output('multipleMatch');

  /// Creates a combinational resource-selection encoder.
  ResourceSelectionEncoder({
    required Logic selectionMask,
    super.name = 'resource_selection_encoder',
  })  : resourceCount = selectionMask.width,
        super(
          definitionName: 'ResourceSelectionEncoder_N${selectionMask.width}',
        ) {
    if (resourceCount < 1) {
      throw ArgumentError.value(
        resourceCount,
        'selectionMask.width',
        'Must be positive.',
      );
    }

    this.selectionMask = addInput(
      'selectionMask',
      selectionMask,
      width: resourceCount,
    );
    final anySelected = this.selectionMask.or().named('${name}_any_selected');
    final multipleSelected = (this.selectionMask &
            (this.selectionMask - Const(1, width: resourceCount)))
        .or()
        .named('${name}_multiple_selected');
    final resourceWidth = widthFor(resourceCount);
    Logic encodedResource = Const(0, width: resourceWidth);
    for (var index = resourceCount - 1; index >= 0; index--) {
      encodedResource = mux(
        this.selectionMask[index],
        Const(index, width: resourceWidth),
        encodedResource,
      ).named('${name}_selected_resource_$index');
    }

    addOutput('resource', width: resourceWidth) <= encodedResource;
    addOutput('selected') <= anySelected;
    addOutput('noMatch') <= ~anySelected;
    addOutput('multipleMatch') <= multipleSelected;
  }
}
