// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// config_ready_valid_index_pool.dart
// Configurator for a ready/valid index pool.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A [Configurator] for [ReadyValidIndexPool].
/// {@category Component Config}
class ReadyValidIndexPoolConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-allocation';

  /// Controls the number of allocatable indices.
  final IntConfigKnob capacityKnob = IntConfigKnob(value: 4);

  @override
  final String name = 'Ready/Valid Index Pool';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs =
      UnmodifiableMapView({'Capacity': capacityKnob});

  @override
  Module createModule() {
    final capacity = max(1, capacityKnob.value);
    final indexWidth = max(1, capacity.log2Ceil);
    return ReadyValidIndexPool(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      allocation:
          IrrevocableReadyValidInterface<Logic>(Logic(width: indexWidth)),
      release:
          ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: indexWidth)),
      capacity: capacity,
    );
  }
}
