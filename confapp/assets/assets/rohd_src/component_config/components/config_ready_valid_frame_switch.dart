// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// config_ready_valid_frame_switch.dart
// Configurator for a framed ready/valid switch.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A [Configurator] for [ReadyValidFrameSwitch].
/// {@category Component Config}
class ReadyValidFrameSwitchConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'ready-valid';

  /// Controls the number of framed inputs.
  final IntConfigKnob inputCountKnob = IntConfigKnob(value: 2);

  /// Controls the number of framed outputs.
  final IntConfigKnob outputCountKnob = IntConfigKnob(value: 2);

  /// Controls the payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  @override
  final String name = 'Ready/Valid Frame Switch';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Input Count': inputCountKnob,
    'Output Count': outputCountKnob,
    'Data Width': dataWidthKnob,
  });

  @override
  Module createModule() {
    final inputCount = max(1, inputCountKnob.value);
    final outputCount = max(1, outputCountKnob.value);
    final dataWidth = max(max(1, dataWidthKnob.value), outputCount.log2Ceil);
    ReadyValidInterface<Frame<Logic>> channel(String name) =>
        ReadyAndValidInterface<Frame<Logic>>(
            Frame(Logic(name: name, width: dataWidth)));
    return ReadyValidFrameSwitch<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstreams: List.generate(inputCount, (index) => channel('input_$index')),
      downstreams:
          List.generate(outputCount, (index) => channel('output_$index')),
      destinationGenerator: (data) =>
          data.getRange(0, max(1, outputCount.log2Ceil)),
    );
  }
}
