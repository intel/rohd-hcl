// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// cache_model_description.dart
// Immutable geometry shared by whole-cache execution backends.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';

/// Legacy name for [CacheModelDescription].
@Deprecated('Use CacheModelDescription instead.')
typedef BehavioralCacheDescription = CacheModelDescription;

/// Elaboration-time contract for the built-in round-robin behavioral cache.
class CacheModelDescription implements BehavioralModelDescription {
  /// Complete configuration identity used by execution images.
  final String identity;

  /// Cache sets.
  final int setCount;

  /// Ways in each set.
  final int waysPerSet;

  /// Transaction ports.
  final int portCount;

  /// Total outstanding transaction capacity.
  final int maxOutstanding;

  /// Operations that may begin per cycle.
  final int operationsPerCycle;

  /// Cycles from acceptance until an operation is eligible.
  final int operationLatency;

  /// Widths of the packed request fields, in least-significant-first order.
  final Map<String, int> requestFields;

  /// Widths of the packed response fields, in least-significant-first order.
  final Map<String, int> responseFields;

  /// Widths of the packed eviction fields, in least-significant-first order.
  final Map<String, int> evictionFields;

  /// Whether the model has the cycle timing of `SerializedCache`.
  final bool serialized;

  /// Data-array read latency of serialized timing.
  final int dataReadLatency;

  /// Backing-store read latency of serialized timing.
  final int backingReadLatency;

  /// Backing-store blocks present when the cache was constructed, by
  /// address.
  ///
  /// Generated models start with these contents, as the Dart model does.
  final Map<BigInt, ({LogicValue data, LogicValue metadata})> initialBacking;

  /// Freezes the elaborated contract without retaining live signals.
  CacheModelDescription({
    required this.identity,
    required this.setCount,
    required this.waysPerSet,
    required this.portCount,
    required this.maxOutstanding,
    required this.operationsPerCycle,
    required this.operationLatency,
    required Map<String, int> requestFields,
    required Map<String, int> responseFields,
    required Map<String, int> evictionFields,
    Map<BigInt, ({LogicValue data, LogicValue metadata})> initialBacking =
        const {},
    this.serialized = false,
    this.dataReadLatency = 1,
    this.backingReadLatency = 0,
  })  : initialBacking = Map.unmodifiable(initialBacking),
        requestFields = Map.unmodifiable(requestFields),
        responseFields = Map.unmodifiable(responseFields),
        evictionFields = Map.unmodifiable(evictionFields);

  /// Packed width of a channel.
  int packedWidth(Map<String, int> fields) =>
      fields.values.fold(0, (a, b) => a + b);

  /// Least-significant bit offset of a field.
  int offset(Map<String, int> fields, String name) {
    var offset = 0;
    for (final entry in fields.entries) {
      if (entry.key == name) {
        return offset;
      }
      offset += entry.value;
    }
    throw ArgumentError.value(name, 'name', 'Unknown cache field.');
  }

  @override
  String get kind => 'behavioralCache';

  @override
  Map<String, int> get inputPorts => {
        'clk': 1,
        'reset': 1,
        for (var p = 0; p < portCount; p++) ...{
          'port_${p}_request_cache_request': packedWidth(requestFields),
          'port_${p}_request_valid': 1,
          'port_${p}_response_ready': 1,
          'port_${p}_eviction_ready': 1,
        },
      };

  @override
  Map<String, int> get outputPorts => {
        for (var p = 0; p < portCount; p++) ...{
          'port_${p}_tokenConflict': 1,
          'port_${p}_request_ready': 1,
          'port_${p}_response_cache_response': packedWidth(responseFields),
          'port_${p}_response_valid': 1,
          'port_${p}_eviction_cache_eviction': packedWidth(evictionFields),
          'port_${p}_eviction_valid': 1,
        },
      };
}
