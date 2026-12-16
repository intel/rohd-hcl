// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// shared_multi_queue_image.dart
// Stable logical image for shared-capacity queues.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/src/memory/state/logical_state_images.dart';

/// Stable logical state for ordered queues sharing one capacity.
///
/// The image records only queue order and aggregate capacity. Physical slots,
/// free-list state, and next-slot links are intentionally excluded.
/// {@category Memory}
class SharedMultiQueueImage<DataType extends Object> {
  /// Current schema version.
  static const version = 1;

  /// Stable schema identifier.
  static const kind = 'rohd_hcl.shared_multi_queue';

  /// Maximum number of retained items across all [queues].
  final int capacity;

  /// Ordered items in each logical queue.
  final List<List<DataType>> queues;

  /// Creates a shared multi-queue image.
  SharedMultiQueueImage({
    required this.capacity,
    required Iterable<Iterable<DataType>> queues,
  }) : queues = List.unmodifiable(
          queues.map(List<DataType>.unmodifiable),
        ) {
    if (capacity <= 0 || this.queues.isEmpty) {
      throw ArgumentError('Capacity and queue count must be positive.');
    }
    if (occupancy > capacity) {
      throw ArgumentError(
          'Queue occupancy $occupancy exceeds capacity $capacity.');
    }
  }

  /// Number of logical queues.
  int get queueCount => queues.length;

  /// Number of retained items across every logical queue.
  int get occupancy => queues.fold(0, (total, queue) => total + queue.length);

  /// Encodes this image independently of physical slot organization.
  Map<String, Object?> toJson(StateValueEncoder<DataType> encodeData) => {
        'kind': kind,
        'version': version,
        'capacity': capacity,
        'queues': [
          for (final queue in queues)
            [for (final item in queue) encodeData(item)],
        ],
      };

  /// Decodes a shared multi-queue image.
  static SharedMultiQueueImage<DataType> fromJson<DataType extends Object>(
    Map<String, Object?> json,
    StateValueDecoder<DataType> decodeData,
  ) {
    if (json['kind'] != kind || json['version'] != version) {
      throw const FormatException(
          'Expected $kind state image version $version.');
    }
    final capacity = json['capacity'];
    final encodedQueues = json['queues'];
    if (capacity is! int || capacity <= 0) {
      throw const FormatException('capacity must be a positive integer.');
    }
    if (encodedQueues is! List<Object?> || encodedQueues.isEmpty) {
      throw const FormatException('queues must be a non-empty list.');
    }
    final queues = <List<DataType>>[];
    for (final encodedQueue in encodedQueues) {
      if (encodedQueue is! List<Object?>) {
        throw const FormatException('Every queue must be a list.');
      }
      queues.add([for (final item in encodedQueue) decodeData(item)]);
    }
    final occupancy = queues.fold(0, (total, queue) => total + queue.length);
    if (occupancy > capacity) {
      throw FormatException(
          'Queue occupancy $occupancy exceeds capacity $capacity.');
    }
    return SharedMultiQueueImage(capacity: capacity, queues: queues);
  }
}
