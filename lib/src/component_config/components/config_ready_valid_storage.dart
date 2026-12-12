// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// config_ready_valid_storage.dart
// Configurators for ready/valid storage components.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

ReadyAndValidInterface<Logic> _channel(Logic data) =>
    ReadyAndValidInterface<Logic>(data);

/// A [Configurator] for [ReadyValidAsyncFifo].
/// {@category Component Config}
class ReadyValidAsyncFifoConfigurator extends Configurator {
  /// Controls the data width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  /// Controls the logical FIFO capacity.
  final IntConfigKnob depthKnob = IntConfigKnob(value: 4);

  /// Controls the number of CDC synchronization stages.
  final IntConfigKnob syncStagesKnob = IntConfigKnob(value: 2);

  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'ready-valid';

  @override
  Module createModule() {
    final data = Logic(name: 'data', width: dataWidthKnob.value);
    return ReadyValidAsyncFifo<Logic>(
      writeClk: Logic(name: 'writeClk'),
      readClk: Logic(name: 'readClk'),
      writeReset: Logic(name: 'writeReset'),
      readReset: Logic(name: 'readReset'),
      upstream: _channel(data),
      downstream: _channel(data.clone()),
      depth: depthKnob.value,
      syncStages: syncStagesKnob.value,
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Data Width': dataWidthKnob,
        'Depth': depthKnob,
        'Synchronization Stages': syncStagesKnob,
      };

  @override
  String get name => 'Ready/Valid Asynchronous FIFO';
}

/// A [Configurator] for [ReadyValidRegister].
/// {@category Component Config}
class ReadyValidRegisterConfigurator extends Configurator {
  /// Controls the buffered payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'ready-valid';

  @override
  Module createModule() {
    final data = Logic(name: 'data', width: dataWidthKnob.value);
    return ReadyValidRegister<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstream: _channel(data),
      downstream: _channel(data.clone()),
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {'Data Width': dataWidthKnob};

  @override
  String get name => 'Ready/Valid Register';
}

/// A [Configurator] for [ReadyValidFallThroughBuffer].
/// {@category Component Config}
class ReadyValidFallThroughBufferConfigurator extends Configurator {
  /// Controls the buffered payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'ready-valid';

  @override
  Module createModule() {
    final data = Logic(name: 'data', width: dataWidthKnob.value);
    return ReadyValidFallThroughBuffer<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstream: _channel(data),
      downstream: _channel(data.clone()),
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {'Data Width': dataWidthKnob};

  @override
  String get name => 'Ready/Valid Fall-Through Buffer';
}

/// A [Configurator] for [ReadyValidElasticPipeline].
/// {@category Component Config}
class ReadyValidElasticPipelineConfigurator extends Configurator {
  /// Controls the pipeline payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  /// Controls the number of elastic stages.
  final IntConfigKnob depthKnob = IntConfigKnob(value: 2);

  /// Enables combinational bypass through empty stages.
  final ToggleConfigKnob fallThroughKnob = ToggleConfigKnob(value: false);

  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'ready-valid';

  @override
  Module createModule() {
    final data = Logic(name: 'data', width: dataWidthKnob.value);
    return ReadyValidElasticPipeline<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstream: _channel(data),
      downstream: _channel(data.clone()),
      depth: depthKnob.value,
      fallThrough: fallThroughKnob.value,
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Data Width': dataWidthKnob,
        'Depth': depthKnob,
        'Fall-Through': fallThroughKnob,
      };

  @override
  String get name => 'Ready/Valid Elastic Pipeline';
}
