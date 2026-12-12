// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// config_round_robin_arbiter.dart
// Configurator for a round-robin arbiter.
//
// 2023 December 26
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:collection';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A [Configurator] for round-robin arbitration composition.
/// {@category Component Config}
class RoundRobinArbiterConfigurator extends Configurator {
  static final _policyByImplementation = <Type, ArbitrationPolicy>{
    MaskRoundRobinArbiter: maskRoundRobinArbitrationPolicy,
    RotateRoundRobinArbiter: rotateRoundRobinArbitrationPolicy,
  };

  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'arbitration';

  /// A knob controlling the number of requests and grants.
  final IntConfigKnob numRequestKnob = PositiveIntConfigKnob(value: 4);

  /// A knob controlling the implementation.
  final ChoiceConfigKnob<Type> implementationKnob = ChoiceConfigKnob(
    [MaskRoundRobinArbiter, RotateRoundRobinArbiter],
    value: MaskRoundRobinArbiter,
    choiceLabels: const {
      MaskRoundRobinArbiter: 'MaskRoundRobinArbiter',
      RotateRoundRobinArbiter: 'RotateRoundRobinArbiter',
    },
  );

  /// A knob selecting which event advances the arbitration policy.
  final ChoiceConfigKnob<ArbitrationAdvanceMode> advancementKnob =
      ChoiceConfigKnob(
    ArbitrationAdvanceMode.values,
    value: ArbitrationAdvanceMode.onGrant,
  );

  /// A knob selecting how the granted owner is retained.
  final ChoiceConfigKnob<ArbitrationRetentionPolicy> retentionKnob =
      ChoiceConfigKnob(
    ArbitrationRetentionPolicy.values,
    value: ArbitrationRetentionPolicy.none,
  );

  @override
  final String name = 'Round Robin Arbiter';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Number of Requestors': numRequestKnob,
    'Implementation': implementationKnob,
    'Advancement': advancementKnob,
    'Retention': retentionKnob,
  });

  @override
  Module createModule() {
    final reqs = List.generate(numRequestKnob.value, (i) => Logic());

    if (advancementKnob.value == ArbitrationAdvanceMode.onGrant &&
        retentionKnob.value == ArbitrationRetentionPolicy.none &&
        implementationKnob.value == MaskRoundRobinArbiter) {
      return MaskRoundRobinArbiter(reqs,
          clk: Logic(),
          reset: Logic(),
          definitionName: 'MaskRoundRobinArbiter');
    } else if (advancementKnob.value == ArbitrationAdvanceMode.onGrant &&
        retentionKnob.value == ArbitrationRetentionPolicy.none &&
        implementationKnob.value == RotateRoundRobinArbiter) {
      return RotateRoundRobinArbiter(reqs,
          clk: Logic(),
          reset: Logic(),
          definitionName: 'RotateRoundRobinArbiter');
    }

    final policy = _policyByImplementation[implementationKnob.value] ??
        (throw RohdHclException('Unknown round robin type.'));
    final usesAcceptance =
        advancementKnob.value == ArbitrationAdvanceMode.onAccepted ||
            retentionKnob.value == ArbitrationRetentionPolicy.holdUntilAccepted;
    final usesCompletion =
        advancementKnob.value == ArbitrationAdvanceMode.onCompletion;
    final usesExplicitRelease =
        retentionKnob.value == ArbitrationRetentionPolicy.lockUntilRelease;
    return PolicyArbiter(
      reqs,
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      policy: policy,
      advanceMode: advancementKnob.value,
      retentionPolicy: retentionKnob.value,
      accepted: usesAcceptance ? Logic(name: 'accepted') : null,
      complete: usesCompletion ? Logic(name: 'complete') : null,
      captureOwner: usesExplicitRelease ? Logic(name: 'captureOwner') : null,
      releaseOwner: usesExplicitRelease ? Logic(name: 'releaseOwner') : null,
    );
  }
}
