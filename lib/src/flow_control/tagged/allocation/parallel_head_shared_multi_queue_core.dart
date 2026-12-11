// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// parallel_head_shared_multi_queue_core.dart
// Action-driven shared queues with concurrently visible heads.
//
// 2026 December 9
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Output contract for action-driven shared queues with parallel heads.
///
/// The parent offers `enqueue` with a pool-tagged payload and `dequeue`
/// with a queue index. Each action is taken only when its corresponding
/// `can` output is high. A set [headAvailableQueues] bit guarantees that a
/// dequeue of that queue can be taken on the same edge.
/// {@category Flow Control}
abstract interface class ParallelHeadSharedMultiQueueAction<T extends Logic> {
  /// Whether the offered enqueue can be taken.
  Logic get canEnqueue;

  /// Whether the offered dequeue can be taken.
  Logic get canDequeue;

  /// Payload at the head of each logical queue.
  List<T> get queueHeads;

  /// One bit per queue with a serviceable cached head.
  Logic get headAvailableQueues;

  /// One bit per queue dequeued on this edge.
  Logic get dequeueAcceptedQueues;

  /// One bit per nonempty queue.
  Logic get nonEmptyQueues;

  /// One bit per queue awaiting a head refill.
  Logic get headRefillPendingQueues;

  /// Occupancy of each logical queue.
  List<Logic> get queueOccupancies;

  /// Number of occupied payload slots.
  Logic get occupancy;

  /// Number of free payload slots.
  Logic get availableCount;

  /// High when no payload slots are occupied.
  Logic get empty;

  /// High when every payload slot is occupied before same-edge release.
  Logic get full;

  /// High when an offered enqueue has an invalid queue index.
  Logic get invalidEnqueueQueue;
}

/// Constructs an action-driven parallel-head queue implementation.
typedef ParallelHeadSharedMultiQueueActionBuilder<T extends Logic>
    = ParallelHeadSharedMultiQueueAction<T> Function({
  required Logic clk,
  required Logic reset,
  required Logic flush,
  required Logic enqueue,
  required PoolRequest<T> enqueueData,
  required Logic dequeue,
  required Logic dequeueQueue,
  required int queueCount,
  required int capacity,
  required String name,
});

/// Named construction recipe for an action-driven parallel-head queue.
class ParallelHeadSharedMultiQueueActionFunctor<T extends Logic> {
  // The call boundary retains the payload type and its runtime check.
  // ignore: unsafe_variance
  final ParallelHeadSharedMultiQueueActionBuilder<T> _build;

  /// Stable implementation identity.
  final String identity;

  /// Creates a construction recipe.
  const ParallelHeadSharedMultiQueueActionFunctor(this.identity, this._build);

  /// Builds one queue bank.
  ParallelHeadSharedMultiQueueAction<T> call({
    required Logic clk,
    required Logic reset,
    required Logic flush,
    required Logic enqueue,
    required PoolRequest<T> enqueueData,
    required Logic dequeue,
    required Logic dequeueQueue,
    required int queueCount,
    required int capacity,
    required String name,
  }) =>
      _build(
        clk: clk,
        reset: reset,
        flush: flush,
        enqueue: enqueue,
        enqueueData: enqueueData,
        dequeue: dequeue,
        dequeueQueue: dequeueQueue,
        queueCount: queueCount,
        capacity: capacity,
        name: name,
      );
}

/// Register-backed shared queues with one cached head per queue.
///
/// Each item occupies one shared slot; cached heads do not add capacity.
/// Enqueue and dequeue may share an edge, including replacement when full.
/// Reset and destructive flush clear all queues; flush blocks both actions.
/// {@category Flow Control}
class CachedHeadSharedMultiQueueCore<T extends Logic> extends Module
    implements ParallelHeadSharedMultiQueueAction<T> {
  /// Number of logical queues.
  final int queueCount;

  /// Number of shared payload slots.
  final int capacity;

  @override
  Logic get canEnqueue => output('canEnqueue');
  @override
  Logic get canDequeue => output('canDequeue');
  @override
  late final List<T> queueHeads;
  @override
  late final List<Logic> queueOccupancies;
  @override
  Logic get headAvailableQueues => output('headAvailableQueues');
  @override
  Logic get dequeueAcceptedQueues => output('dequeueAcceptedQueues');
  @override
  Logic get nonEmptyQueues => output('nonEmptyQueues');
  @override
  Logic get headRefillPendingQueues => output('headRefillPendingQueues');
  @override
  Logic get occupancy => output('occupancy');
  @override
  Logic get availableCount => output('availableCount');
  @override
  Logic get empty => output('empty');
  @override
  Logic get full => output('full');
  @override
  Logic get invalidEnqueueQueue => output('invalidEnqueueQueue');

  /// High when an offered dequeue has an invalid queue index.
  Logic get invalidDequeueQueue => output('invalidDequeueQueue');

  /// High when an offered dequeue selects an empty queue.
  Logic get dequeueEmpty => output('dequeueEmpty');

  /// High when an offered dequeue selects a head awaiting refill.
  Logic get dequeueHeadUnavailable => output('dequeueHeadUnavailable');

  /// High when an in-range enqueue cannot acquire a slot.
  Logic get capacityExhausted => output('capacityExhausted');

  /// Creates a register-backed action-driven queue bank.
  CachedHeadSharedMultiQueueCore({
    required Logic clk,
    required Logic reset,
    required Logic enqueue,
    required PoolRequest<T> enqueueData,
    required Logic dequeue,
    required Logic dequeueQueue,
    required this.queueCount,
    required this.capacity,
    Logic? flush,
    super.name = 'cached_head_shared_multi_queue_core',
  }) : super(
          definitionName: 'CachedHeadSharedMultiQueueCore_'
              'Q${queueCount}_C${capacity}_'
              '${flush == null ? 'NoFlush' : 'Flush'}_'
              '${payloadShapeIdentity(enqueueData)}',
        ) {
    if (queueCount < 1 || capacity < 1) {
      throw ArgumentError('queueCount and capacity must be positive.');
    }
    final queueIndexWidth = max(1, queueCount.log2Ceil);
    final slotIndexWidth = max(1, capacity.log2Ceil);
    if (enqueueData.poolCount != queueCount ||
        enqueueData.pool.width != queueIndexWidth ||
        dequeueQueue.width != queueIndexWidth) {
      throw ArgumentError(
        'Every queue identity must select exactly $queueCount queues.',
      );
    }
    if (enqueue.width != 1 || dequeue.width != 1) {
      throw ArgumentError('Queue actions must be one bit.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localFlush = flush == null ? Const(0) : addInput('flush', flush);
    final localEnqueue = addInput('enqueue', enqueue);
    final localData = addTypedInput('enqueueData', enqueueData);
    final localDequeue = addInput('dequeue', dequeue);
    final localQueue = addInput(
      'dequeueQueue',
      dequeueQueue,
      width: queueIndexWidth,
    );
    final countWidth = max(1, (capacity + 1).log2Ceil);
    queueHeads = UnmodifiableListView([
      for (var queue = 0; queue < queueCount; queue++)
        addTypedPayloadOutput(this, 'queueHead$queue', localData.data),
    ]);
    queueOccupancies = UnmodifiableListView([
      for (var queue = 0; queue < queueCount; queue++)
        addOutput('queueOccupancy$queue', width: countWidth),
    ]);
    addOutput('canEnqueue');
    addOutput('canDequeue');
    addOutput('headAvailableQueues', width: queueCount);
    addOutput('dequeueAcceptedQueues', width: queueCount);
    addOutput('nonEmptyQueues', width: queueCount);
    addOutput('headRefillPendingQueues', width: queueCount);
    addOutput('occupancy', width: countWidth);
    addOutput('availableCount', width: countWidth);
    addOutput('empty');
    addOutput('full');
    addOutput('invalidEnqueueQueue');
    addOutput('invalidDequeueQueue');
    addOutput('dequeueEmpty');
    addOutput('dequeueHeadUnavailable');
    addOutput('capacityExhausted');

    final storageReset = localReset | localFlush;
    final heads = List.generate(
      queueCount,
      (queue) => Logic(name: '${name}_head_$queue', width: slotIndexWidth),
    );
    final tails = List.generate(
      queueCount,
      (queue) => Logic(name: '${name}_tail_$queue', width: slotIndexWidth),
    );
    final counts = List.generate(
      queueCount,
      (queue) => Logic(name: '${name}_count_$queue', width: countWidth),
    );
    final cachedHeads = List.generate(
      queueCount,
      (queue) => localData.data.cloneTyped(name: '${name}_cached_head_$queue'),
    );
    final cachedNext = List.generate(
      queueCount,
      (queue) =>
          Logic(name: '${name}_cached_next_$queue', width: slotIndexWidth),
    );
    final payloads = List.generate(
      capacity,
      (slot) => localData.data.cloneTyped(name: '${name}_payload_$slot'),
    );
    final nextSlots = List.generate(
      capacity,
      (slot) => Logic(name: '${name}_next_$slot', width: slotIndexWidth),
    );
    final enqueueSelections = List.generate(
      queueCount,
      (queue) => localData.pool.eq(queue),
    );
    final dequeueSelections = List.generate(queueCount, localQueue.eq);
    final enqueueQueueValid = enqueueSelections.rconcat().or();
    final dequeueQueueValid = dequeueSelections.rconcat().or();
    final headAvailable = [for (final count in counts) count.neq(0)];

    Logic selectedHead = Const(0, width: slotIndexWidth);
    Logic selectedCount = Const(0, width: countWidth);
    Logic selectedNext = Const(0, width: slotIndexWidth);
    for (var queue = queueCount - 1; queue >= 0; queue--) {
      selectedHead = mux(dequeueSelections[queue], heads[queue], selectedHead);
      selectedCount = mux(
        dequeueSelections[queue],
        counts[queue],
        selectedCount,
      );
      selectedNext = mux(
        dequeueSelections[queue],
        cachedNext[queue],
        selectedNext,
      );
    }
    Logic successorPayload = Const(0, width: localData.data.width);
    Logic successorNext = Const(0, width: slotIndexWidth);
    for (var slot = capacity - 1; slot >= 0; slot--) {
      successorPayload = mux(
        selectedNext.eq(slot),
        payloads[slot],
        successorPayload,
      );
      successorNext = mux(
        selectedNext.eq(slot),
        nextSlots[slot],
        successorNext,
      );
    }

    final selectedNonEmpty = selectedCount.neq(0);
    canDequeue <= dequeueQueueValid & selectedNonEmpty & ~localFlush;
    final dequeueAccepted = localDequeue & canDequeue;
    final allocationAction = Logic(name: '${name}_allocate');
    final allocator = MultiIndexPool(
      clk: localClk,
      reset: storageReset,
      quiesce: Const(0),
      allocate: [allocationAction],
      release: [dequeueAccepted],
      releaseIndices: [selectedHead],
      restore: Const(0),
      restoreMask: Const(0, width: capacity),
      capacity: capacity,
      selectionMode: IndexAllocationSelectionMode.scalarCompatibility,
      name: '${name}_allocator',
    );
    final allocationValid = allocator.allocationValid.single;
    final allocatedSlot = allocator.allocationIndices.single;
    final enqueueEligible = enqueueQueueValid & ~localFlush;
    allocationAction <= localEnqueue & enqueueEligible;
    canEnqueue <= enqueueEligible & allocationValid;
    final enqueueAccepted = localEnqueue & canEnqueue;
    final enqueueToQueue = [
      for (var queue = 0; queue < queueCount; queue++)
        enqueueAccepted & enqueueSelections[queue],
    ];
    final dequeueFromQueue = [
      for (var queue = 0; queue < queueCount; queue++)
        dequeueAccepted & dequeueSelections[queue],
    ];
    final appendToQueue = [
      for (var queue = 0; queue < queueCount; queue++)
        enqueueToQueue[queue] &
            counts[queue].neq(0) &
            ~(dequeueFromQueue[queue] & counts[queue].eq(1)),
    ];

    occupancy <= allocator.allocatedCount;
    availableCount <= allocator.availableCount;
    empty <= allocator.allocatedCount.eq(0);
    full <= allocator.exhausted;
    nonEmptyQueues <= headAvailable.rconcat();
    headAvailableQueues <=
        mux(localFlush, Const(0, width: queueCount), headAvailable.rconcat());
    headRefillPendingQueues <= Const(0, width: queueCount);
    dequeueAcceptedQueues <= dequeueFromQueue.rconcat();
    for (var queue = 0; queue < queueCount; queue++) {
      queueHeads[queue] <= cachedHeads[queue];
      queueOccupancies[queue] <= counts[queue];
    }
    invalidEnqueueQueue <= localEnqueue & ~enqueueQueueValid;
    invalidDequeueQueue <= localDequeue & ~dequeueQueueValid;
    dequeueEmpty <= localDequeue & dequeueQueueValid & ~selectedNonEmpty;
    // No refill stalls occur, but an unknown selection remains diagnostic X.
    dequeueHeadUnavailable <=
        localDequeue & dequeueQueueValid & selectedNonEmpty & ~selectedNonEmpty;
    capacityExhausted <= localEnqueue & enqueueQueueValid & ~allocationValid;

    Sequential(
      localClk,
      reset: storageReset,
      resetValues: {
        for (final head in heads) head: 0,
        for (final tail in tails) tail: 0,
        for (final count in counts) count: 0,
        for (final next in cachedNext) next: 0,
      },
      [
        for (var slot = 0; slot < capacity; slot++) ...[
          If(
            enqueueAccepted & allocatedSlot.eq(slot),
            then: [payloads[slot] < localData.data],
          ),
          for (var queue = 0; queue < queueCount; queue++)
            If(
              appendToQueue[queue] & tails[queue].eq(slot),
              then: [nextSlots[slot] < allocatedSlot],
            ),
        ],
        for (var queue = 0; queue < queueCount; queue++)
          If(
            enqueueToQueue[queue] & dequeueFromQueue[queue],
            then: [
              If(
                counts[queue].eq(1),
                then: [
                  heads[queue] < allocatedSlot,
                  tails[queue] < allocatedSlot,
                  cachedHeads[queue] < localData.data,
                  cachedNext[queue] < 0,
                ],
                orElse: [
                  heads[queue] < selectedNext,
                  tails[queue] < allocatedSlot,
                  cachedHeads[queue] < successorPayload,
                  If(
                    counts[queue].eq(2),
                    then: [cachedNext[queue] < allocatedSlot],
                    orElse: [cachedNext[queue] < successorNext],
                  ),
                ],
              ),
            ],
            orElse: [
              If(
                enqueueToQueue[queue],
                then: [
                  If(
                    counts[queue].eq(0),
                    then: [
                      heads[queue] < allocatedSlot,
                      cachedHeads[queue] < localData.data,
                      cachedNext[queue] < 0,
                    ],
                    orElse: [
                      If(
                        counts[queue].eq(1),
                        then: [cachedNext[queue] < allocatedSlot],
                      ),
                    ],
                  ),
                  tails[queue] < allocatedSlot,
                  counts[queue] < counts[queue] + 1,
                ],
              ),
              If(
                dequeueFromQueue[queue],
                then: [
                  If(
                    counts[queue].eq(1),
                    then: [
                      heads[queue] < 0,
                      tails[queue] < 0,
                      cachedNext[queue] < 0,
                    ],
                    orElse: [
                      heads[queue] < selectedNext,
                      cachedHeads[queue] < successorPayload,
                      If(
                        counts[queue].eq(2),
                        then: [cachedNext[queue] < 0],
                        orElse: [cachedNext[queue] < successorNext],
                      ),
                    ],
                  ),
                  counts[queue] < counts[queue] - 1,
                ],
              ),
            ],
          ),
      ],
    );
  }
}

/// Creates the register-backed action queue recipe.
ParallelHeadSharedMultiQueueActionFunctor<T>
    cachedHeadSharedMultiQueueCoreFunctor<T extends Logic>() =>
        ParallelHeadSharedMultiQueueActionFunctor(
          'registerLinkedCachedHeads',
          ({
            required clk,
            required reset,
            required flush,
            required enqueue,
            required enqueueData,
            required dequeue,
            required dequeueQueue,
            required queueCount,
            required capacity,
            required name,
          }) =>
              CachedHeadSharedMultiQueueCore<T>(
            clk: clk,
            reset: reset,
            flush: flush,
            enqueue: enqueue,
            enqueueData: enqueueData,
            dequeue: dequeue,
            dequeueQueue: dequeueQueue,
            queueCount: queueCount,
            capacity: capacity,
            name: name,
          ),
        );
