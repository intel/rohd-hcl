// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// config_ready_valid_framed_lane_compactor.dart
// Configurator for a framed ready/valid lane compactor.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A [Configurator] for [ReadyValidFramedLaneCompactor].
/// {@category Component Config}
class ReadyValidFramedLaneCompactorConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.dataflow;

  @override
  String get subcategory => 'layout';

  /// Controls the number of physical lanes.
  final IntConfigKnob laneCountKnob = IntConfigKnob(value: 4);

  /// Controls the width of each lane.
  final IntConfigKnob laneWidthKnob = IntConfigKnob(value: 8);

  @override
  final String name = 'Ready/Valid Framed Lane Compactor';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Lane Count': laneCountKnob,
    'Lane Width': laneWidthKnob,
  });

  @override
  Module createModule() {
    final laneCount = max(1, laneCountKnob.value);
    final laneWidth = max(1, laneWidthKnob.value);
    TypedLogicArray<Logic, LogicValue> lanes(String name) =>
        TypedLogicArray<Logic, LogicValue>(
            [laneCount], ({name}) => Logic(name: name, width: laneWidth),
            name: name);
    final upstream = ReadyAndValidInterface<Frame<MaskedLanes<Logic>>>(Frame(
      MaskedLanes(lanes('input_lanes'), Logic(width: laneCount)),
    ));
    final downstream =
        IrrevocableReadyValidInterface<Frame<CompactedLanes<Logic>>>(Frame(
      CompactedLanes(lanes('output_lanes'),
          countWidth: max(1, (laneCount + 1).log2Ceil)),
    ));
    return ReadyValidFramedLaneCompactor<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstream: upstream,
      downstream: downstream,
    );
  }
}
