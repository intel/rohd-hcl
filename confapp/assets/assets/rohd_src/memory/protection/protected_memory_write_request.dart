// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// protected_memory_write_request.dart
// Implementation of Protected Memory Write Request.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A ready/valid payload for a protected memory write.
///
/// The mask selects complete logical lanes. The payload is deliberately
/// independent of a particular ECC codec so the same request can drive parity,
/// ECC, or other lane-protected storage.
class ProtectedMemoryWriteRequest<T extends Logic> extends LogicStructure {
  /// Address of the word to update.
  Logic get addr => elements[0];

  /// New logical word data.
  T get data => elements[1] as T;

  /// Lane-granular write mask.
  Logic get laneMask => elements[2];

  /// Width of the logical data word.
  int get dataWidth => data.width;

  /// Width of the memory address.
  final int addrWidth;

  /// Number of logical lanes selected by [laneMask].
  final int laneCount;

  /// Creates a packed protected-memory write request payload.
  ProtectedMemoryWriteRequest({
    required int dataWidth,
    required int addrWidth,
    required int laneCount,
    String name = 'protected_memory_write_request',
  }) : this._(
            Logic(name: 'data', width: dataWidth), addrWidth, laneCount, name);

  /// Creates a request whose data follows a detached clone of [schema].
  ProtectedMemoryWriteRequest.typed(
    T schema, {
    required int addrWidth,
    required int laneCount,
    String name = 'protected_memory_write_request',
  }) : this._(cloneTypedPayload(schema, name: 'data'), addrWidth, laneCount,
            name);

  ProtectedMemoryWriteRequest._(
      Logic data, this.addrWidth, this.laneCount, String name)
      : super([
          Logic(name: 'addr', width: addrWidth),
          data,
          Logic(name: 'laneMask', width: laneCount),
        ], name: name) {
    if (data is! T) {
      throw ArgumentError(
          'Use ProtectedMemoryWriteRequest.typed for a specialized payload.');
    }
  }

  @override
  ProtectedMemoryWriteRequest<T> clone({String? name}) =>
      ProtectedMemoryWriteRequest<T>.typed(data,
          addrWidth: addrWidth, laneCount: laneCount, name: name ?? this.name);
}
