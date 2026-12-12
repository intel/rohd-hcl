// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// generational_tag_observation_bridge.dart
// Implementation of Generational Tag Observation Bridge.
//
// 2026 September 6
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Isolates generational observations behind a module boundary.
///
/// This is useful when a validator consumes identities originating in a
/// parent module whose ready/valid outputs must not become structurally
/// dependent on those observations.
class GenerationalTagObservationBridge extends Module {
  /// Forwarded generational identities.
  late final List<GenerationalTag> observations;

  /// Creates an observation isolation bridge.
  GenerationalTagObservationBridge({
    required List<GenerationalTag> identities,
    super.name = 'generational_tag_observation_bridge',
  }) : super(
          definitionName:
              'GenerationalTagObservationBridge_N${identities.length}_'
              'T${payloadWidthsLabel(identities.map((id) => id.tag))}_'
              'G${payloadWidthsLabel(identities.map((id) => id.generation))}',
        ) {
    if (identities.isEmpty) {
      throw ArgumentError.value(identities, 'identities', 'Must not be empty.');
    }
    observations = [
      for (var index = 0; index < identities.length; index++)
        addTypedInput(
          'identity$index',
          identities[index],
        )
    ];
  }
}
