// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// config_lifo.dart
// Configurator for LIFO storage variants.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A [Configurator] for [Lifo] and [ReadyValidLifo].
/// {@category Component Config}
class LifoConfigurator extends Configurator {
  /// Controls the width of each stored entry.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  /// Controls the number of entries retained by the stack.
  final IntConfigKnob depthKnob = IntConfigKnob(value: 4);

  /// Selects the ready/valid interface variant.
  final ToggleConfigKnob readyValidKnob = ToggleConfigKnob(value: false);

  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'storage';

  @override
  Module createModule() {
    final data = Logic(name: 'data', width: dataWidthKnob.value);
    if (readyValidKnob.value) {
      return ReadyValidLifo<Logic>(
        clk: Logic(name: 'clk'),
        reset: Logic(name: 'reset'),
        upstream: ReadyAndValidInterface<Logic>(data),
        downstream: ReadyAndValidInterface<Logic>(data.clone()),
        depth: depthKnob.value,
      );
    }

    return Lifo<Logic>(
      Logic(name: 'clk'),
      Logic(name: 'reset'),
      pushEnable: Logic(name: 'pushEnable'),
      pushData: data,
      popEnable: Logic(name: 'popEnable'),
      replaceTopEnable: Logic(name: 'replaceTopEnable'),
      replaceTopData: data.clone(),
      depth: depthKnob.value,
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Data Width': dataWidthKnob,
        'Depth': depthKnob,
        'Ready/Valid': readyValidKnob,
      };

  @override
  String get name => 'LIFO';
}
