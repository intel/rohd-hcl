// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// shared_multi_queue_model.dart
// Independent logical model of shared-capacity queues.
//
// 2026 September 8
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';

import 'package:rohd_hcl/src/memory/state/shared_multi_queue_image.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';

/// Result status for a shared multi-queue operation.
enum SharedMultiQueueOperationStatus {
  /// The operation changed logical queue state.
  accepted,

  /// The selected queue is outside the configured domain.
  invalidQueue,

  /// An enqueue could not acquire shared capacity.
  full,

  /// A dequeue selected an empty logical queue.
  empty,
}

/// Result of one modeled shared multi-queue dequeue.
class SharedMultiQueueDequeueResult<DataType extends Object> {
  /// Result status.
  final SharedMultiQueueOperationStatus status;

  /// Removed data when [status] is
  /// [SharedMultiQueueOperationStatus.accepted].
  final DataType? data;

  /// Creates a modeled dequeue result.
  const SharedMultiQueueDequeueResult(this.status, {this.data});
}

/// Independent logical model of ordered queues sharing one capacity.
///
/// This model intentionally uses ordinary software queues rather than the
/// hardware implementation's physical slots and links.
class SharedMultiQueueModel<DataType extends Object>
    with SoftwareStateTransactionEndpoint<SharedMultiQueueImage<DataType>> {
  /// Number of logical queues.
  final int queueCount;

  /// Aggregate number of retained items.
  final int capacity;

  final Map<int, Queue<DataType>> _queues = {};
  int _occupancy = 0;

  /// Creates an empty shared multi-queue model.
  SharedMultiQueueModel({
    required this.queueCount,
    required this.capacity,
  }) {
    if (queueCount <= 0 || capacity <= 0) {
      throw ArgumentError('queueCount and capacity must be positive.');
    }
    reset();
  }

  /// Number of retained items across every queue.
  int get occupancy => _occupancy;

  /// Number of unused shared slots.
  int get availableCount => capacity - occupancy;

  /// Number of retained items in each logical queue.
  List<int> get queueOccupancies => List.unmodifiable(
      Iterable.generate(queueCount, (queue) => _queues[queue]?.length ?? 0));

  /// Current logical image.
  @override
  SharedMultiQueueImage<DataType> get image => SharedMultiQueueImage(
        capacity: capacity,
        queues: Iterable.generate(
            queueCount, (queue) => _queues[queue] ?? <DataType>[]),
      );

  /// Adds [data] to [queue].
  SharedMultiQueueOperationStatus enqueue(int queue, DataType data) {
    if (!_queueInRange(queue)) {
      return SharedMultiQueueOperationStatus.invalidQueue;
    }
    if (occupancy == capacity) {
      return SharedMultiQueueOperationStatus.full;
    }
    (_queues[queue] ??= Queue<DataType>()).addLast(data);
    _occupancy++;
    return SharedMultiQueueOperationStatus.accepted;
  }

  /// Removes and returns the head of [queue].
  SharedMultiQueueDequeueResult<DataType> dequeue(int queue) {
    if (!_queueInRange(queue)) {
      return const SharedMultiQueueDequeueResult(
          SharedMultiQueueOperationStatus.invalidQueue);
    }
    final selected = _queues[queue];
    if (selected == null) {
      return const SharedMultiQueueDequeueResult(
          SharedMultiQueueOperationStatus.empty);
    }
    final data = selected.removeFirst();
    _occupancy--;
    if (selected.isEmpty) {
      _queues.remove(queue);
    }
    return SharedMultiQueueDequeueResult(
      SharedMultiQueueOperationStatus.accepted,
      data: data,
    );
  }

  /// Clears every logical queue.
  void reset() {
    _queues.clear();
    _occupancy = 0;
  }

  /// Replaces state from a compatible logical image.
  @override
  void load(SharedMultiQueueImage<DataType> image) {
    if (image.capacity != capacity || image.queueCount != queueCount) {
      throw ArgumentError(
          'Image must have capacity $capacity and $queueCount queues.');
    }
    reset();
    for (final (index, queue) in image.queues.indexed) {
      if (queue.isNotEmpty) {
        _queues[index] = Queue<DataType>.of(queue);
        _occupancy += queue.length;
      }
    }
  }

  bool _queueInRange(int queue) => queue >= 0 && queue < queueCount;
}
