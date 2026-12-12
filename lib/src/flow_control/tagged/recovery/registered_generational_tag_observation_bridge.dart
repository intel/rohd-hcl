// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// registered_generational_tag_observation_bridge.dart
// Implementation of Registered Generational Tag Observation Bridge.
//
// 2026 September 6
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Registers generational observations before exposing them to a consumer.
///
/// Sampling the identity fields adds an explicit cycle of latency between the
/// producer and the consumer.
class RegisteredGenerationalTagObservationBridge extends Module {
  /// Registered generational identities.
  late final List<GenerationalTag> observations;

  /// Creates a registered observation boundary.
  RegisteredGenerationalTagObservationBridge({
    required Logic clk,
    required Logic reset,
    required List<GenerationalTag> identities,
    super.name = 'registered_generational_tag_observation_bridge',
  }) : super(
          definitionName: 'RegisteredGenerationalTagObservationBridge_'
              'N${identities.length}_'
              'T${payloadWidthsLabel(identities.map((id) => id.tag))}_'
              'G${payloadWidthsLabel(identities.map((id) => id.generation))}',
        ) {
    if (identities.isEmpty) {
      throw ArgumentError.value(identities, 'identities', 'Must not be empty.');
    }
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final inputs = [
      for (var index = 0; index < identities.length; index++)
        addTypedInput('identity$index', identities[index])
    ];
    observations = [
      for (var index = 0; index < identities.length; index++)
        addTypedPayloadOutput(this, 'observation$index', inputs[index])
    ];
    for (var index = 0; index < identities.length; index++) {
      Sequential(localClk, reset: localReset, resetValues: {
        observations[index].tag: 0,
        observations[index].generation: 0,
      }, [
        observations[index].tag < inputs[index].tag,
        observations[index].generation < inputs[index].generation,
      ]);
    }
  }
}
