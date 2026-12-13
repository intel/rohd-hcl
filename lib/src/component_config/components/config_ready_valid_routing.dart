// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// config_ready_valid_routing.dart
// Configurators for ready/valid routing components.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

List<ReadyAndValidInterface<Logic>> _channels(int count, int width) =>
    List.generate(
        count,
        (_) =>
            ReadyAndValidInterface<Logic>(Logic(name: 'data', width: width)));

/// A [Configurator] for priority and round-robin ready/valid muxes.
/// {@category Component Config}
class ReadyValidMuxConfigurator extends Configurator {
  /// Selects the arbitration policy.
  final ChoiceConfigKnob<Type> policyKnob = ChoiceConfigKnob(
    [ReadyValidPriorityMux, ReadyValidRoundRobinMux],
    value: ReadyValidPriorityMux,
    choiceLabels: const {
      ReadyValidPriorityMux: 'ReadyValidPriorityMux',
      ReadyValidRoundRobinMux: 'ReadyValidRoundRobinMux',
    },
  );

  /// Controls the number of arbitrated inputs.
  final IntConfigKnob inputCountKnob = IntConfigKnob(value: 2);

  /// Controls the payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'ready-valid';

  @override
  Module createModule() {
    final inputCount = max(1, inputCountKnob.value);
    final inputs = _channels(inputCount, dataWidthKnob.value);
    final output = ReadyAndValidInterface<Logic>(
        Logic(name: 'data', width: dataWidthKnob.value));
    return policyKnob.value == ReadyValidPriorityMux
        ? ReadyValidPriorityMux<Logic>(
            upstreams: inputs,
            downstream: output,
          )
        : ReadyValidRoundRobinMux<Logic>(
            clk: Logic(name: 'clk'),
            reset: Logic(name: 'reset'),
            upstreams: inputs,
            downstream: output,
          );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Policy': policyKnob,
        'Input Count': inputCountKnob,
        'Data Width': dataWidthKnob,
      };

  @override
  String get name => 'Ready/Valid Mux';
}

/// A [Configurator] for [ReadyValidDemux].
/// {@category Component Config}
class ReadyValidDemuxConfigurator extends Configurator {
  /// Controls the number of routed outputs.
  final IntConfigKnob outputCountKnob = IntConfigKnob(value: 2);

  /// Controls the payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'ready-valid';

  @override
  Module createModule() {
    final outputCount = max(1, outputCountKnob.value);
    return ReadyValidDemux<Logic>(
      upstream: ReadyAndValidInterface<Logic>(
          Logic(name: 'data', width: dataWidthKnob.value)),
      downstreams: _channels(outputCount, dataWidthKnob.value),
      select: Logic(name: 'select', width: max(1, outputCount.log2Ceil)),
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Output Count': outputCountKnob,
        'Data Width': dataWidthKnob,
      };

  @override
  String get name => 'Ready/Valid Demux';
}

/// A [Configurator] for [ReadyValidBroadcastFork].
/// {@category Component Config}
class ReadyValidBroadcastForkConfigurator extends Configurator {
  /// Controls the number of broadcast outputs.
  final IntConfigKnob outputCountKnob = IntConfigKnob(value: 2);

  /// Controls the payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'ready-valid';

  @override
  Module createModule() => ReadyValidBroadcastFork<Logic>(
      upstream: ReadyAndValidInterface<Logic>(
          Logic(name: 'data', width: dataWidthKnob.value)),
      downstreams:
          _channels(max(1, outputCountKnob.value), dataWidthKnob.value));

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Output Count': outputCountKnob,
        'Data Width': dataWidthKnob,
      };

  @override
  String get name => 'Ready/Valid Broadcast Fork';
}

/// A [Configurator] for [ReadyValidSelectiveFork].
/// {@category Component Config}
class ReadyValidSelectiveForkConfigurator extends Configurator {
  /// Controls the number of selectable outputs.
  final IntConfigKnob outputCountKnob = IntConfigKnob(value: 2);

  /// Controls the payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'ready-valid';

  @override
  Module createModule() {
    final outputCount = max(1, outputCountKnob.value);
    return ReadyValidSelectiveFork<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstream: ReadyAndValidInterface<Logic>(
          Logic(name: 'data', width: dataWidthKnob.value)),
      downstreams: _channels(outputCount, dataWidthKnob.value),
      selection: Logic(name: 'selection', width: outputCount),
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Output Count': outputCountKnob,
        'Data Width': dataWidthKnob,
      };

  @override
  String get name => 'Ready/Valid Selective Fork';
}

/// A [Configurator] for [ReadyValidJoin].
/// {@category Component Config}
class ReadyValidJoinConfigurator extends Configurator {
  /// Controls the payload width of each input.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'ready-valid';

  @override
  Module createModule() {
    final first = Logic(name: 'first_data', width: dataWidthKnob.value);
    final second = Logic(name: 'second_data', width: dataWidthKnob.value);
    return ReadyValidJoin<Logic, Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      first: ReadyAndValidInterface<Logic>(first),
      second: ReadyAndValidInterface<Logic>(second),
      downstream: ReadyAndValidInterface<JoinedPayload<Logic, Logic>>(
          JoinedPayload(first.clone(), second.clone())),
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {'Data Width': dataWidthKnob};

  @override
  String get name => 'Ready/Valid Join';
}

/// A [Configurator] for [ReadyValidSwitch].
/// {@category Component Config}
class ReadyValidSwitchConfigurator extends Configurator {
  /// Controls the number of switch inputs.
  final IntConfigKnob inputCountKnob = IntConfigKnob(value: 2);

  /// Controls the number of switch outputs.
  final IntConfigKnob outputCountKnob = IntConfigKnob(value: 2);

  /// Controls the payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'ready-valid';

  @override
  Module createModule() {
    final inputCount = max(1, inputCountKnob.value);
    final outputCount = max(1, outputCountKnob.value);
    final destinationWidth = max(1, outputCount.log2Ceil);
    final dataWidth = max(destinationWidth, dataWidthKnob.value);
    return ReadyValidSwitch<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstreams: _channels(inputCount, dataWidth),
      downstreams: _channels(outputCount, dataWidth),
      destinationGenerator: (data) => data.getRange(0, destinationWidth),
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Input Count': inputCountKnob,
        'Output Count': outputCountKnob,
        'Data Width': dataWidthKnob,
      };

  @override
  String get name => 'Ready/Valid Switch';
}

/// A [Configurator] for [ReadyValidCrossbar].
/// {@category Component Config}
class ReadyValidCrossbarConfigurator extends Configurator {
  /// Controls the number of crossbar inputs.
  final IntConfigKnob inputCountKnob = IntConfigKnob(value: 2);

  /// Controls the number of crossbar outputs.
  final IntConfigKnob outputCountKnob = IntConfigKnob(value: 2);

  /// Controls the payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'ready-valid';

  @override
  Module createModule() {
    final inputCount = max(1, inputCountKnob.value);
    final outputCount = max(1, outputCountKnob.value);
    return ReadyValidCrossbar<Logic>(
      upstreams: _channels(inputCount, dataWidthKnob.value),
      downstreams: _channels(outputCount, dataWidthKnob.value),
      grant: Logic(name: 'grant', width: inputCount * outputCount),
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Input Count': inputCountKnob,
        'Output Count': outputCountKnob,
        'Data Width': dataWidthKnob,
      };

  @override
  String get name => 'Ready/Valid Crossbar';
}
