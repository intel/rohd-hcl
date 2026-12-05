// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_pool_request.dart
// Protocol-neutral pool-tagged payload.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';

/// A payload that selects one of a fixed number of resource pools.
/// {@category Flow Control}
class PoolRequest<LogicType extends Logic> extends LogicStructure {
  /// Request payload.
  LogicType get data => elements[0] as LogicType;

  /// Selected resource-pool index.
  Logic get pool => elements[1];

  /// Number of selectable resource pools.
  final int poolCount;

  /// Creates a pool-tagged request payload.
  PoolRequest(LogicType data, {required this.poolCount, String? name})
      : super([data, Logic(name: 'pool', width: max(1, poolCount.log2Ceil))],
            name: name ?? '${data.name}_pool_request') {
    if (poolCount < 1) {
      throw ArgumentError.value(poolCount, 'poolCount', 'Must be positive.');
    }
  }

  PoolRequest._clone(LogicStructure original, this.poolCount, {String? name})
      : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  PoolRequest<LogicType> clone({String? name}) =>
      PoolRequest<LogicType>._clone(this, poolCount, name: name);
}
