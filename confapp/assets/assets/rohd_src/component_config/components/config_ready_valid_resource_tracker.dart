// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// config_ready_valid_resource_tracker.dart
// Configurator for a ready/valid resource lifecycle tracker.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A [Configurator] for [ReadyValidResourceTracker].
/// {@category Component Config}
class ReadyValidResourceTrackerConfigurator extends Configurator {
  @override
  ComponentCategory get category => ComponentCategory.flowControl;

  @override
  String get subcategory => 'tagged-scheduling';

  /// Controls the number of independently tracked resources.
  final IntConfigKnob resourceCountKnob = IntConfigKnob(value: 2);

  /// Controls the number of tracked transaction keys.
  final IntConfigKnob keyCountKnob = IntConfigKnob(value: 4);

  /// Controls the request and response payload width.
  final IntConfigKnob dataWidthKnob = IntConfigKnob(value: 8);

  @override
  final String name = 'Ready/Valid Resource Tracker';

  @override
  late final Map<String, ConfigKnob<dynamic>> knobs = UnmodifiableMapView({
    'Resource Count': resourceCountKnob,
    'Key Count': keyCountKnob,
    'Data Width': dataWidthKnob,
  });

  @override
  Module createModule() {
    final resourceCount = max(1, resourceCountKnob.value);
    final keyCount = max(1, keyCountKnob.value);
    final dataWidth = max(1, dataWidthKnob.value);
    final tagWidth = max(1, keyCount.log2Ceil);
    ResourceTransaction<Logic> transaction(String name) =>
        ResourceTransaction(Logic(name: name, width: dataWidth),
            tagWidth: tagWidth, resourceCount: resourceCount);
    return ReadyValidResourceTracker<Logic, Logic>(
      clk: Logic(name: 'clk'),
      reset: Logic(name: 'reset'),
      upstreamRequests: ReadyAndValidInterface<ResourceTransaction<Logic>>(
          transaction('upstream_request')),
      downstreamRequests: ReadyAndValidInterface<ResourceTransaction<Logic>>(
          transaction('downstream_request')),
      downstreamResponses: ReadyAndValidInterface<Tagged<Logic>>(Tagged(
          Logic(name: 'downstream_response', width: dataWidth),
          tagWidth: tagWidth)),
      upstreamResponses: ReadyAndValidInterface<ResourceTransaction<Logic>>(
          transaction('upstream_response')),
      resourceCount: resourceCount,
      maxTrackedKeys: keyCount,
      cancellation:
          ReadyAndValidInterface<TagCancel>(TagCancel(tagWidth: tagWidth)),
    );
  }
}
