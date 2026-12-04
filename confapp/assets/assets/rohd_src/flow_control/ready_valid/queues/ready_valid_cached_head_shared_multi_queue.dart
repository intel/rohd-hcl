// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_cached_head_shared_multi_queue.dart
// Shared-capacity queues with independently visible cached heads.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Shared-capacity queues with stable, concurrently visible heads.
///
/// The parallel heads are non-consuming peeks. [dequeueRequest] selects at most
/// one queue to commit per cycle, leaving arbitration policy outside storage.
/// This shape supports virtual channels, virtual output queues, QoS classes,
/// DMA channels, memory-controller bank queues, descriptor schedulers, and
/// partitioned issue or retry queues.
///
/// A set bit in [headAvailableQueues] guarantees that an in-range valid
/// [dequeueRequest] selecting that queue is accepted in the same cycle. An
/// implementation with a pending refill or another temporary hazard must clear
/// the corresponding availability bit rather than expose a head it cannot
/// commit. This invariant allows schedulers to treat an accepted use of a
/// visible head as the dequeue event without adding another reservation stage.
abstract interface class ParallelHeadSharedMultiQueue<LogicType extends Logic>
    implements ReadyValidStorageStatus {
  /// Number of independently ordered logical queues.
  int get queueCount;

  /// Width required to identify every logical queue.
  int get queueIndexWidth;

  /// Pool-tagged stream adding items to logical queues.
  ReadyValidInterface<PoolRequest<LogicType>> get enqueue;

  /// Stream committing removal of one selected visible head.
  ReadyValidInterface<Logic> get dequeueRequest;

  /// Cached head payload for every logical queue.
  ///
  /// An entry is meaningful only while its bit in [headAvailableQueues] is set.
  List<LogicType> get queueHeads;

  /// One bit per logical queue whose cached head is available.
  ///
  /// Selecting a set bit with a valid [dequeueRequest] must make that request
  /// ready and commit the removal on the same edge.
  Logic get headAvailableQueues;

  /// One bit per accepted selected-head removal.
  Logic get dequeueAcceptedQueues;

  /// One bit per non-empty logical queue.
  Logic get nonEmptyQueues;

  /// One bit per logical queue waiting for a head refill.
  Logic get headRefillPendingQueues;

  /// Number of retained items in each logical queue.
  List<Logic> get queueOccupancies;

  /// Number of physical slots available for enqueue.
  Logic get availableCount;

  /// High when a valid enqueue names a queue outside [queueCount].
  Logic get invalidEnqueueQueue;
}

/// Builds one parallel-head shared multi-queue implementation.
typedef ParallelHeadSharedMultiQueueBuilder<LogicType extends Logic>
    = ParallelHeadSharedMultiQueue<LogicType> Function({
  required Logic clk,
  required Logic reset,
  required Logic flush,
  required ReadyValidInterface<PoolRequest<LogicType>> enqueue,
  required ReadyValidInterface<Logic> dequeueRequest,
  required int queueCount,
  required int capacity,
  required String name,
});

/// Late-bound implementation of a parallel-head shared multi-queue.
class ParallelHeadSharedMultiQueueFunctor<LogicType extends Logic> {
  // The public call boundary retains the payload type and its runtime check.
  // ignore: unsafe_variance
  final ParallelHeadSharedMultiQueueBuilder<LogicType> _build;

  /// Stable SystemVerilog-safe implementation identity.
  final String identity;

  /// Creates a named parallel-head shared multi-queue implementation functor.
  const ParallelHeadSharedMultiQueueFunctor(this.identity, this._build);

  /// Instantiates the selected shared multi-queue implementation.
  ParallelHeadSharedMultiQueue<LogicType> call({
    required Logic clk,
    required Logic reset,
    required Logic flush,
    required ReadyValidInterface<PoolRequest<LogicType>> enqueue,
    required ReadyValidInterface<Logic> dequeueRequest,
    required int queueCount,
    required int capacity,
    required String name,
  }) =>
      _build(
        clk: clk,
        reset: reset,
        flush: flush,
        enqueue: enqueue,
        dequeueRequest: dequeueRequest,
        queueCount: queueCount,
        capacity: capacity,
        name: name,
      );
}

/// Register-backed shared queues with one stable cached head per queue.
///
/// Every retained item occupies exactly one slot in the common physical pool;
/// cached heads mirror their allocated slots and do not add logical capacity.
/// Deeper payloads and next-slot links remain in common arrays. One selected
/// dequeue and one enqueue may be accepted per cycle, including immediate reuse
/// of the released slot while full.
///
/// Head payloads remain stable until their queue is selected by an accepted
/// [dequeueRequest], replaced by [flush], or populated from an empty queue.
/// The portable register implementation refills a successor head on the
/// dequeue edge, so every non-empty queue has an available head. A future
/// synchronous-memory implementation may temporarily distinguish
/// [nonEmptyQueues] from [headAvailableQueues] while a refill is pending.
///
/// The entire structure has one enqueue and one dequeue server. Parallel head
/// visibility permits arbitration across queues but does not imply concurrent
/// removal from several queues. Queue reservation, admission limits, and
/// service policy remain external and can use [queueOccupancies] and
/// [availableCount].
///
/// The ready signal on [enqueue] is the admission authority. During a
/// simultaneous dequeue from a full pool it may be high even while the
/// registered [full] output is high because the released slot can be reused on
/// that edge.
///
/// [flush] blocks requests and makes no heads available before clearing all
/// queues on the active edge.
/// {@category Memory}
class ReadyValidCachedHeadSharedMultiQueue<LogicType extends Logic>
    extends Module implements ParallelHeadSharedMultiQueue<LogicType> {
  @override
  final int queueCount;

  @override
  final int capacity;

  @override
  final int queueIndexWidth;

  /// Width required to identify every physical slot.
  final int slotIndexWidth;

  @override
  late final ReadyValidInterface<PoolRequest<LogicType>> enqueue;

  @override
  late final ReadyValidInterface<Logic> dequeueRequest;

  @override
  late final List<LogicType> queueHeads;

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

  /// High when a valid enqueue names a queue outside [queueCount].
  @override
  Logic get invalidEnqueueQueue => output('invalidEnqueueQueue');

  /// High when a valid dequeue request names a queue outside [queueCount].
  Logic get invalidDequeueQueue => output('invalidDequeueQueue');

  /// High when a valid dequeue request selects an empty queue.
  Logic get dequeueEmpty => output('dequeueEmpty');

  /// High when a valid dequeue selects a non-empty head awaiting refill.
  Logic get dequeueHeadUnavailable => output('dequeueHeadUnavailable');

  /// High when a valid in-range enqueue cannot acquire a physical slot.
  Logic get capacityExhausted => output('capacityExhausted');

  /// Module clock.
  @protected
  late final Logic clk;

  /// Module reset.
  @protected
  late final Logic reset;

  /// Destructive synchronous flush.
  @protected
  late final Logic flush;

  /// Creates register-backed shared queues with parallel cached heads.
  ReadyValidCachedHeadSharedMultiQueue({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<PoolRequest<LogicType>> enqueue,
    required ReadyValidInterface<Logic> dequeueRequest,
    required this.queueCount,
    required this.capacity,
    Logic? flush,
    super.name = 'ready_valid_cached_head_shared_multi_queue',
  })  : queueIndexWidth = max(1, queueCount.log2Ceil),
        slotIndexWidth = max(1, capacity.log2Ceil),
        super(
          definitionName: 'ReadyValidCachedHeadSharedMultiQueue_'
              'Q${queueCount}_C${capacity}_'
              '${flush == null ? 'NoFlush' : 'Flush'}_'
              '${enqueue.data.data.name}_${payloadShapeIdentity(enqueue.data)}',
        ) {
    if (queueCount < 1 || capacity < 1) {
      throw ArgumentError('queueCount and capacity must be positive.');
    }
    if (enqueue.data.poolCount != queueCount ||
        enqueue.data.pool.width != queueIndexWidth ||
        dequeueRequest.data.width != queueIndexWidth) {
      throw ArgumentError(
          'Every queue identity must select exactly $queueCount queues.');
    }
    enqueue.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    dequeueRequest.requireProviderComposableWith(
        ReadyValidContract.readyAndValid,
        consumerName: name);

    this.clk = addInput('clk', clk);
    this.reset = addInput('reset', reset);
    this.flush = flush == null ? Const(0) : addInput('flush', flush);
    this.enqueue = addPairInterface(
      enqueue,
      PairRole.consumer,
      uniquify: (original) => 'enqueue_$original',
    );
    this.dequeueRequest = addPairInterface(
      dequeueRequest,
      PairRole.consumer,
      uniquify: (original) => 'dequeueRequest_$original',
    );

    final countWidth = max(1, (capacity + 1).log2Ceil);
    queueHeads = UnmodifiableListView([
      for (var queue = 0; queue < queueCount; queue++)
        addTypedPayloadOutput(this, 'queueHead$queue', this.enqueue.data.data),
    ]);
    queueOccupancies = UnmodifiableListView([
      for (var queue = 0; queue < queueCount; queue++)
        addOutput('queueOccupancy$queue', width: countWidth),
    ]);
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

    final storageReset =
        (this.reset | this.flush).named('${name}_storage_reset');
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
      (queue) =>
          this.enqueue.data.data.cloneTyped(name: '${name}_cached_head_$queue'),
    );
    final cachedNextSlots = List.generate(
      queueCount,
      (queue) =>
          Logic(name: '${name}_cached_next_$queue', width: slotIndexWidth),
    );
    final payloads = List.generate(
      capacity,
      (slot) =>
          this.enqueue.data.data.cloneTyped(name: '${name}_payload_$slot'),
    );
    final nextSlots = List.generate(
      capacity,
      (slot) => Logic(name: '${name}_next_$slot', width: slotIndexWidth),
    );

    final enqueueSelections = List.generate(
      queueCount,
      (queue) => this
          .enqueue
          .data
          .pool
          .eq(Const(queue, width: queueIndexWidth))
          .named('${name}_enqueue_queue_$queue'),
    );
    final dequeueSelections = List.generate(
      queueCount,
      (queue) => this
          .dequeueRequest
          .data
          .eq(Const(queue, width: queueIndexWidth))
          .named('${name}_dequeue_queue_$queue'),
    );
    final enqueueQueueValid =
        enqueueSelections.rconcat().or().named('${name}_enqueue_queue_valid');
    final dequeueQueueValid =
        dequeueSelections.rconcat().or().named('${name}_dequeue_queue_valid');
    final headAvailable = [
      for (var queue = 0; queue < queueCount; queue++)
        counts[queue].neq(0).named('${name}_head_available_$queue'),
    ];

    Logic selectedHead = Const(0, width: slotIndexWidth);
    Logic selectedCount = Const(0, width: countWidth);
    Logic selectedNext = Const(0, width: slotIndexWidth);
    for (var queue = queueCount - 1; queue >= 0; queue--) {
      selectedHead = mux(dequeueSelections[queue], heads[queue], selectedHead);
      selectedCount =
          mux(dequeueSelections[queue], counts[queue], selectedCount);
      selectedNext =
          mux(dequeueSelections[queue], cachedNextSlots[queue], selectedNext);
    }
    Logic successorPayload = Const(0, width: this.enqueue.data.data.width);
    Logic successorNext = Const(0, width: slotIndexWidth);
    for (var slot = capacity - 1; slot >= 0; slot--) {
      successorPayload =
          mux(selectedNext.eq(slot), payloads[slot], successorPayload);
      successorNext =
          mux(selectedNext.eq(slot), nextSlots[slot], successorNext);
    }

    final selectedQueueNonEmpty =
        selectedCount.neq(0).named('${name}_selected_queue_non_empty');
    final selectedHeadAvailable = selectedQueueNonEmpty;
    this.dequeueRequest.ready <=
        dequeueQueueValid & selectedHeadAvailable & ~this.flush;
    final dequeueAccepted =
        this.dequeueRequest.accepted.named('${name}_dequeue_accepted');

    final slotAllocation = IrrevocableReadyValidInterface<Logic>(
      Logic(name: '${name}_allocated_slot', width: slotIndexWidth),
    );
    final slotRelease = ReadyAndValidInterface<TagRelease>(
      TagRelease(tagWidth: slotIndexWidth, name: '${name}_slot_release'),
    );
    final allocator = ReadyValidIndexPool(
      clk: this.clk,
      reset: storageReset,
      allocation: slotAllocation,
      release: slotRelease,
      capacity: capacity,
      name: '${name}_slot_allocator',
    );
    slotRelease.valid <= dequeueAccepted;
    slotRelease.data.tag <= selectedHead;
    final enqueueEligible = enqueueQueueValid & ~this.flush;
    slotAllocation.ready <= this.enqueue.valid & enqueueEligible;
    this.enqueue.ready <= enqueueEligible & slotAllocation.valid;
    final enqueueAccepted =
        this.enqueue.accepted.named('${name}_enqueue_accepted');

    final enqueueToQueue = List.generate(
      queueCount,
      (queue) => (enqueueAccepted & enqueueSelections[queue])
          .named('${name}_enqueue_to_$queue'),
    );
    final dequeueFromQueue = List.generate(
      queueCount,
      (queue) => (dequeueAccepted & dequeueSelections[queue])
          .named('${name}_dequeue_from_$queue'),
    );
    final appendToQueue = List.generate(
      queueCount,
      (queue) => (enqueueToQueue[queue] &
              counts[queue].neq(0) &
              ~(dequeueFromQueue[queue] & counts[queue].eq(1)))
          .named('${name}_append_to_$queue'),
    );

    occupancy <= allocator.allocatedCount;
    availableCount <= allocator.availableCount;
    empty <= allocator.allocatedCount.eq(0);
    full <= allocator.exhausted;
    nonEmptyQueues <=
        counts.map((count) => count.neq(0)).toList(growable: false).rconcat();
    headAvailableQueues <=
        mux(this.flush, Const(0, width: queueCount), headAvailable.rconcat());
    headRefillPendingQueues <= Const(0, width: queueCount);
    dequeueAcceptedQueues <= dequeueFromQueue.rconcat();
    for (var queue = 0; queue < queueCount; queue++) {
      queueHeads[queue] <= cachedHeads[queue];
      queueOccupancies[queue] <= counts[queue];
    }
    invalidEnqueueQueue <= this.enqueue.valid & ~enqueueQueueValid;
    invalidDequeueQueue <= this.dequeueRequest.valid & ~dequeueQueueValid;
    dequeueEmpty <=
        this.dequeueRequest.valid & dequeueQueueValid & ~selectedQueueNonEmpty;
    dequeueHeadUnavailable <=
        this.dequeueRequest.valid &
            dequeueQueueValid &
            selectedQueueNonEmpty &
            ~selectedHeadAvailable;
    capacityExhausted <=
        this.enqueue.valid & enqueueQueueValid & ~slotAllocation.valid;

    Sequential(this.clk, reset: storageReset, resetValues: {
      for (final head in heads) head: 0,
      for (final tail in tails) tail: 0,
      for (final count in counts) count: 0,
      for (final next in cachedNextSlots) next: 0,
    }, [
      for (var slot = 0; slot < capacity; slot++) ...[
        If(enqueueAccepted & slotAllocation.data.eq(slot), then: [
          payloads[slot] < this.enqueue.data.data,
        ]),
        for (var queue = 0; queue < queueCount; queue++)
          If(appendToQueue[queue] & tails[queue].eq(slot), then: [
            nextSlots[slot] < slotAllocation.data,
          ]),
      ],
      for (var queue = 0; queue < queueCount; queue++)
        If(enqueueToQueue[queue] & dequeueFromQueue[queue], then: [
          If(counts[queue].eq(1), then: [
            heads[queue] < slotAllocation.data,
            tails[queue] < slotAllocation.data,
            cachedHeads[queue] < this.enqueue.data.data,
            cachedNextSlots[queue] < 0,
          ], orElse: [
            heads[queue] < selectedNext,
            tails[queue] < slotAllocation.data,
            cachedHeads[queue] < successorPayload,
            If(counts[queue].eq(2), then: [
              cachedNextSlots[queue] < slotAllocation.data,
            ], orElse: [
              cachedNextSlots[queue] < successorNext,
            ]),
          ]),
        ], orElse: [
          If(enqueueToQueue[queue], then: [
            If(counts[queue].eq(0), then: [
              heads[queue] < slotAllocation.data,
              cachedHeads[queue] < this.enqueue.data.data,
              cachedNextSlots[queue] < 0,
            ], orElse: [
              If(counts[queue].eq(1), then: [
                cachedNextSlots[queue] < slotAllocation.data,
              ]),
            ]),
            tails[queue] < slotAllocation.data,
            counts[queue] < counts[queue] + 1,
          ]),
          If(dequeueFromQueue[queue], then: [
            If(counts[queue].eq(1), then: [
              heads[queue] < 0,
              tails[queue] < 0,
              cachedNextSlots[queue] < 0,
            ], orElse: [
              heads[queue] < selectedNext,
              cachedHeads[queue] < successorPayload,
              If(counts[queue].eq(2), then: [
                cachedNextSlots[queue] < 0,
              ], orElse: [
                cachedNextSlots[queue] < successorNext,
              ]),
            ]),
            counts[queue] < counts[queue] - 1,
          ]),
        ]),
    ]);
  }
}

/// Creates the portable register-backed cached-head implementation functor.
ParallelHeadSharedMultiQueueFunctor<LogicType>
    readyValidCachedHeadSharedMultiQueueFunctor<LogicType extends Logic>() =>
        ParallelHeadSharedMultiQueueFunctor(
          'registerLinkedCachedHeads',
          ({
            required clk,
            required reset,
            required flush,
            required enqueue,
            required dequeueRequest,
            required queueCount,
            required capacity,
            required name,
          }) =>
              ReadyValidCachedHeadSharedMultiQueue<LogicType>(
            clk: clk,
            reset: reset,
            flush: flush,
            enqueue: enqueue,
            dequeueRequest: dequeueRequest,
            queueCount: queueCount,
            capacity: capacity,
            name: name,
          ),
        );
