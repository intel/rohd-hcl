// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// config_ready_valid_skid_buffer.dart
// Configurator for a ready/valid skid buffer.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A [Configurator] for [ReadyValidSkidBuffer].
/// {@category Component Config}
class ReadyValidSkidBufferConfigurator extends Configurator {
  /// Controls the width of the buffered payload.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'ready-valid';

  @override
  Module createModule() {
    final data = Logic(name: 'data', width: dataWidthKnob.value);
    return ReadyValidSkidBuffer<Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstream: ReadyAndValidInterface<Logic>(data),
      downstream: ReadyAndValidInterface<Logic>(data.clone()),
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Data Width': dataWidthKnob,
      };

  @override
  String get name => 'Ready/Valid Skid Buffer';
}
