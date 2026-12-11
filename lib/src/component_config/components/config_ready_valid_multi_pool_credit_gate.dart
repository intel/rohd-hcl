// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// config_ready_valid_multi_pool_credit_gate.dart
// Configurator for an atomic multi-pool ready/valid credit gate.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A [Configurator] for [ReadyValidMultiPoolCreditGate].
/// {@category Component Config}
class ReadyValidMultiPoolCreditGateConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'credit';

  /// Controls the number of independently accounted pools.
  final IntConfigKnob poolCountKnob = IntConfigKnob(value: 2);

  /// Controls the payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  /// Controls each pool's maximum balance.
  final IntConfigKnob maximumCreditsKnob = IntConfigKnob(value: 4);

  @override
  final String name = 'Ready/Valid Multi-Pool Credit Gate';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Pool Count': poolCountKnob,
    'Data Width': dataWidthKnob,
    'Maximum Credits per Pool': maximumCreditsKnob,
  });

  @override
  Module createModule() {
    final poolCount = max(1, poolCountKnob.value);
    final dataWidth = max(1, dataWidthKnob.value);
    final maximumCredits = max(1, maximumCreditsKnob.value);
    return ReadyValidMultiPoolCreditGate<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstream: ReadyAndValidInterface<Logic>(Logic(width: dataWidth)),
      downstream: ReadyAndValidInterface<Logic>(Logic(width: dataWidth)),
      creditReturns: ReadyAndValidInterface<CreditReturnEvent>(
          CreditReturnEvent(
              countWidth: max(1, (maximumCredits + 1).log2Ceil),
              poolCount: poolCount)),
      requirementGenerator: (_) => List.generate(poolCount,
          (_) => Const(1, width: max(1, (maximumCredits + 1).log2Ceil))),
      maximumCredits: List.filled(poolCount, maximumCredits),
      initialCredits: List.filled(poolCount, maximumCredits),
    );
  }
}
