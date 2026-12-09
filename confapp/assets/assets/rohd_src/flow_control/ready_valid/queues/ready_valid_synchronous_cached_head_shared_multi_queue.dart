// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_synchronous_cached_head_shared_multi_queue.dart
// Cached parallel-head shared queues with synchronous payload and link stores.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

SynchronousMemoryFunctor _selectSharedQueueMemoryFunctor(
  MemoryConfiguration? configuration, {
  required int dataWidth,
  required int depth,
  required int addrWidth,
  required int readLatency,
}) {
  final request = SynchronousMemoryRequest(
    dataWidth: dataWidth,
    addrWidth: addrWidth,
    entryCount: depth,
    writePortCount: 1,
    readPortCount: 1,
    maskedWritePorts: const [false],
    readLatency: readLatency,
    readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
  );
  return resolveMemoryConfiguration(configuration).selectFunctor(request);
}

/// Shared queues with cached heads and independent 1R1W payload/link memories.
///
/// One payload word and successor identity per logical queue remain in flops.
/// Deeper payloads and links occupy independently late-bound synchronous
/// memories. Removing a head from a queue with more entries starts one paired
/// refill read and temporarily clears that queue's head-availability bit.
/// Unrelated queues remain visible and may continue to drain.
///
/// The free-slot allocator, per-queue head/tail/count state, refill ownership,
/// and cached heads are flop sidecars. Every logical item still owns exactly
/// one physical payload slot; cached heads mirror those slots and do not
/// increase [capacity].
///
/// This implementation accepts at most one enqueue and one selected dequeue per
/// cycle. Both memories require one read port, one write port, fixed equal
/// read latency, zero-cycle write commit, and read-first collision behavior.
/// Explicit forwarding handles the link collision created when a two-entry
/// queue is simultaneously dequeued and appended.
///
/// [flush] blocks requests and makes no heads available. Its active edge
/// clears logical ownership and refill tags without clearing the
/// backing arrays. Responses from pre-flush reads are reported through
/// [staleResponse] and cannot repopulate a cache.
/// {@category Memory}
class ReadyValidSynchronousCachedHeadSharedMultiQueue<LogicType extends Logic>
    extends Module implements ParallelHeadSharedMultiQueue<LogicType> {
  @override
  final int queueCount;

  @override
  final int capacity;

  @override
  final int queueIndexWidth;

  /// Width required to identify every physical slot.
  final int slotIndexWidth;

  /// Requested fixed payload/link read latency.
  final int memoryReadLatency;

  /// Selected payload-memory implementation.
  late final SynchronousMemoryFunctor payloadMemoryFunctor;

  /// Selected link-memory implementation.
  late final SynchronousMemoryFunctor linkMemoryFunctor;

  /// Resolved payload-memory binding.
  late final SynchronousMemoryBinding payloadMemoryBinding;

  /// Resolved link-memory binding.
  late final SynchronousMemoryBinding linkMemoryBinding;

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

  /// High when payload and link response-valid signals disagree.
  Logic get mismatchedMemoryResponse => output('mismatchedMemoryResponse');

  /// High when a memory response has no current refill owner.
  Logic get staleResponse => output('staleResponse');

  /// High when a tagged refill no longer matches the queue's current head.
  Logic get corruptRefillResponse => output('corruptRefillResponse');

  /// Module clock.
  @protected
  late final Logic clk;

  /// Module reset.
  @protected
  late final Logic reset;

  /// Destructive synchronous flush.
  @protected
  late final Logic flush;

  /// Creates memory-backed shared queues with parallel cached heads.
  ReadyValidSynchronousCachedHeadSharedMultiQueue({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<PoolRequest<LogicType>> enqueue,
    required ReadyValidInterface<Logic> dequeueRequest,
    required this.queueCount,
    required this.capacity,
    SynchronousMemoryFunctor? payloadMemoryFunctor,
    SynchronousMemoryFunctor? linkMemoryFunctor,
    MemoryConfiguration? memoryConfiguration,
    this.memoryReadLatency = 1,
    Logic? flush,
    super.name = 'ready_valid_synchronous_cached_head_shared_multi_queue',
  })  : queueIndexWidth = max(1, queueCount.log2Ceil),
        slotIndexWidth = max(1, capacity.log2Ceil),
        super(
          definitionName: 'ReadyValidSynchronousCachedHeadSharedMultiQueue_'
              'Q${queueCount}_C${capacity}_L${memoryReadLatency}_'
              'P${(payloadMemoryFunctor ?? _selectSharedQueueMemoryFunctor(
                    memoryConfiguration,
                    dataWidth: enqueue.data.data.width,
                    depth: capacity,
                    addrWidth: max(1, capacity.log2Ceil),
                    readLatency: memoryReadLatency,
                  )).identity}_'
              'N${(linkMemoryFunctor ?? _selectSharedQueueMemoryFunctor(
                    memoryConfiguration,
                    dataWidth: max(1, capacity.log2Ceil),
                    depth: capacity,
                    addrWidth: max(1, capacity.log2Ceil),
                    readLatency: memoryReadLatency,
                  )).identity}_'
              '${flush == null ? 'NoFlush' : 'Flush'}_'
              '${enqueue.data.data.name}_${payloadShapeIdentity(enqueue.data)}',
        ) {
    this.payloadMemoryFunctor = payloadMemoryFunctor ??
        _selectSharedQueueMemoryFunctor(
          memoryConfiguration,
          dataWidth: enqueue.data.data.width,
          depth: capacity,
          addrWidth: max(1, capacity.log2Ceil),
          readLatency: memoryReadLatency,
        );
    this.linkMemoryFunctor = linkMemoryFunctor ??
        _selectSharedQueueMemoryFunctor(
          memoryConfiguration,
          dataWidth: max(1, capacity.log2Ceil),
          depth: capacity,
          addrWidth: max(1, capacity.log2Ceil),
          readLatency: memoryReadLatency,
        );
    if (queueCount < 1 || capacity < 1 || memoryReadLatency < 1) {
      throw ArgumentError(
          'Queue count, capacity, and memory latency must be positive.');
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
    addOutput('mismatchedMemoryResponse');
    addOutput('staleResponse');
    addOutput('corruptRefillResponse');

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
    final refillPending = List.generate(
      queueCount,
      (queue) => Logic(name: '${name}_refill_pending_$queue'),
    );
    final pendingNextOverrideValid = List.generate(
      queueCount,
      (queue) => Logic(name: '${name}_next_override_valid_$queue'),
    );
    final pendingNextOverride = List.generate(
      queueCount,
      (queue) =>
          Logic(name: '${name}_next_override_$queue', width: slotIndexWidth),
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
        (counts[queue].neq(0) & ~refillPending[queue])
            .named('${name}_head_available_$queue'),
    ];

    Logic selectedHead = Const(0, width: slotIndexWidth);
    Logic selectedCount = Const(0, width: countWidth);
    Logic selectedNext = Const(0, width: slotIndexWidth);
    Logic selectedHeadAvailable = Const(0);
    Logic selectedEnqueueTail = Const(0, width: slotIndexWidth);
    Logic selectedEnqueueCount = Const(0, width: countWidth);
    for (var queue = queueCount - 1; queue >= 0; queue--) {
      selectedHead = mux(dequeueSelections[queue], heads[queue], selectedHead);
      selectedCount =
          mux(dequeueSelections[queue], counts[queue], selectedCount);
      selectedNext =
          mux(dequeueSelections[queue], cachedNextSlots[queue], selectedNext);
      selectedHeadAvailable = mux(
        dequeueSelections[queue],
        headAvailable[queue],
        selectedHeadAvailable,
      );
      selectedEnqueueTail =
          mux(enqueueSelections[queue], tails[queue], selectedEnqueueTail);
      selectedEnqueueCount =
          mux(enqueueSelections[queue], counts[queue], selectedEnqueueCount);
    }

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
    final sameQueueTransfer = [
      for (var queue = 0; queue < queueCount; queue++)
        enqueueToQueue[queue] & dequeueFromQueue[queue],
    ].rconcat().or();
    final append = (enqueueAccepted &
            selectedEnqueueCount.neq(0) &
            ~(sameQueueTransfer & selectedEnqueueCount.eq(1)))
        .named('${name}_append');
    final refillIssue =
        (dequeueAccepted & selectedCount.gt(1)).named('${name}_refill_issue');

    final payloadWrite =
        DataPortInterface(this.enqueue.data.data.width, slotIndexWidth);
    final payloadRead = SynchronousReadDataPortInterface(
      this.enqueue.data.data.width,
      slotIndexWidth,
    );
    final linkWrite = DataPortInterface(slotIndexWidth, slotIndexWidth);
    final linkRead =
        SynchronousReadDataPortInterface(slotIndexWidth, slotIndexWidth);
    payloadWrite.en <= enqueueAccepted;
    payloadWrite.addr <= slotAllocation.data;
    payloadWrite.data <= this.enqueue.data.data;
    payloadRead.en <= refillIssue;
    payloadRead.addr <= selectedNext;
    linkWrite.en <= append;
    linkWrite.addr <= selectedEnqueueTail;
    linkWrite.data <= slotAllocation.data;
    linkRead.en <= refillIssue;
    linkRead.addr <= selectedNext;

    payloadMemoryBinding = this.payloadMemoryFunctor(
      clk: this.clk,
      reset: this.reset,
      writePorts: [payloadWrite],
      readPorts: [payloadRead],
      entryCount: capacity,
      readLatency: memoryReadLatency,
      readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
      name: '${name}_payload_memory',
    );
    linkMemoryBinding = this.linkMemoryFunctor(
      clk: this.clk,
      reset: this.reset,
      writePorts: [linkWrite],
      readPorts: [linkRead],
      entryCount: capacity,
      readLatency: memoryReadLatency,
      readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
      name: '${name}_link_memory',
    );

    final refillTagValid = List.generate(
      memoryReadLatency,
      (stage) => Logic(name: '${name}_refill_tag_valid_$stage'),
    );
    final refillTagQueue = List.generate(
      memoryReadLatency,
      (stage) => Logic(
        name: '${name}_refill_tag_queue_$stage',
        width: queueIndexWidth,
      ),
    );
    final refillTagSlot = List.generate(
      memoryReadLatency,
      (stage) => Logic(
        name: '${name}_refill_tag_slot_$stage',
        width: slotIndexWidth,
      ),
    );
    final responseTagValid = refillTagValid.last;
    final responseQueue = refillTagQueue.last;
    final responseSlot = refillTagSlot.last;
    Logic responseQueuePending = Const(0);
    Logic responseHeadMatches = Const(0);
    Logic responseNextOverrideValid = Const(0);
    Logic responseNextOverride = Const(0, width: slotIndexWidth);
    for (var queue = queueCount - 1; queue >= 0; queue--) {
      responseQueuePending = mux(
        responseQueue.eq(queue),
        refillPending[queue],
        responseQueuePending,
      );
      responseHeadMatches = mux(
        responseQueue.eq(queue),
        heads[queue].eq(responseSlot),
        responseHeadMatches,
      );
      responseNextOverrideValid = mux(
        responseQueue.eq(queue),
        pendingNextOverrideValid[queue],
        responseNextOverrideValid,
      );
      responseNextOverride = mux(
        responseQueue.eq(queue),
        pendingNextOverride[queue],
        responseNextOverride,
      );
    }
    final responsesMatch = payloadRead.valid & linkRead.valid;
    final responseOwned =
        responseTagValid & responseQueuePending & responseHeadMatches;
    final validRefillResponse =
        (responsesMatch & responseOwned).named('${name}_valid_refill_response');
    final anyMemoryResponse = payloadRead.valid | linkRead.valid;
    mismatchedMemoryResponse <= payloadRead.valid ^ linkRead.valid;
    staleResponse <=
        anyMemoryResponse & (~responseTagValid | ~responseQueuePending);
    corruptRefillResponse <=
        responsesMatch &
            responseTagValid &
            responseQueuePending &
            ~responseHeadMatches;

    occupancy <= allocator.allocatedCount;
    availableCount <= allocator.availableCount;
    empty <= allocator.allocatedCount.eq(0);
    full <= allocator.exhausted;
    nonEmptyQueues <=
        counts.map((count) => count.neq(0)).toList(growable: false).rconcat();
    headAvailableQueues <=
        mux(this.flush, Const(0, width: queueCount), headAvailable.rconcat());
    headRefillPendingQueues <= refillPending.rconcat();
    dequeueAcceptedQueues <= dequeueFromQueue.rconcat();
    for (var queue = 0; queue < queueCount; queue++) {
      queueHeads[queue] <= cachedHeads[queue];
      queueOccupancies[queue] <= counts[queue];
    }
    invalidEnqueueQueue <= this.enqueue.valid & ~enqueueQueueValid;
    invalidDequeueQueue <= this.dequeueRequest.valid & ~dequeueQueueValid;
    dequeueEmpty <=
        this.dequeueRequest.valid & dequeueQueueValid & selectedCount.eq(0);
    dequeueHeadUnavailable <=
        this.dequeueRequest.valid &
            dequeueQueueValid &
            selectedCount.neq(0) &
            ~selectedHeadAvailable;
    capacityExhausted <=
        this.enqueue.valid & enqueueQueueValid & ~slotAllocation.valid;

    Sequential(this.clk, reset: storageReset, resetValues: {
      for (final valid in refillTagValid) valid: 0,
      for (final queue in refillTagQueue) queue: 0,
      for (final slot in refillTagSlot) slot: 0,
    }, [
      refillTagValid.first < refillIssue,
      refillTagQueue.first < this.dequeueRequest.data,
      refillTagSlot.first < selectedNext,
      for (var stage = 1; stage < memoryReadLatency; stage++) ...[
        refillTagValid[stage] < refillTagValid[stage - 1],
        refillTagQueue[stage] < refillTagQueue[stage - 1],
        refillTagSlot[stage] < refillTagSlot[stage - 1],
      ],
    ]);

    Sequential(this.clk, reset: storageReset, resetValues: {
      for (final head in heads) head: 0,
      for (final tail in tails) tail: 0,
      for (final count in counts) count: 0,
      for (final next in cachedNextSlots) next: 0,
      for (final pending in refillPending) pending: 0,
      for (final valid in pendingNextOverrideValid) valid: 0,
      for (final next in pendingNextOverride) next: 0,
    }, [
      for (var queue = 0; queue < queueCount; queue++) ...[
        If(enqueueToQueue[queue] & dequeueFromQueue[queue], then: [
          If(counts[queue].eq(1), then: [
            heads[queue] < slotAllocation.data,
            tails[queue] < slotAllocation.data,
            cachedHeads[queue] < this.enqueue.data.data,
            cachedNextSlots[queue] < 0,
            refillPending[queue] < 0,
            pendingNextOverrideValid[queue] < 0,
          ], orElse: [
            heads[queue] < selectedNext,
            tails[queue] < slotAllocation.data,
            refillPending[queue] < 1,
            If(counts[queue].eq(2), then: [
              pendingNextOverrideValid[queue] < 1,
              pendingNextOverride[queue] < slotAllocation.data,
            ], orElse: [
              pendingNextOverrideValid[queue] < 0,
            ]),
          ]),
        ], orElse: [
          If(enqueueToQueue[queue], then: [
            If(counts[queue].eq(0), then: [
              heads[queue] < slotAllocation.data,
              cachedHeads[queue] < this.enqueue.data.data,
              cachedNextSlots[queue] < 0,
              refillPending[queue] < 0,
              pendingNextOverrideValid[queue] < 0,
            ], orElse: [
              If(refillPending[queue] & counts[queue].eq(1), then: [
                pendingNextOverrideValid[queue] < 1,
                pendingNextOverride[queue] < slotAllocation.data,
              ], orElse: [
                If(~refillPending[queue] & counts[queue].eq(1), then: [
                  cachedNextSlots[queue] < slotAllocation.data,
                ]),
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
              refillPending[queue] < 0,
              pendingNextOverrideValid[queue] < 0,
            ], orElse: [
              heads[queue] < selectedNext,
              refillPending[queue] < 1,
              pendingNextOverrideValid[queue] < 0,
            ]),
            counts[queue] < counts[queue] - 1,
          ]),
        ]),
        If(validRefillResponse & responseQueue.eq(queue), then: [
          cachedHeads[queue] < payloadRead.data,
          cachedNextSlots[queue] <
              mux(
                enqueueToQueue[queue] & counts[queue].eq(1),
                slotAllocation.data,
                mux(
                  responseNextOverrideValid,
                  responseNextOverride,
                  linkRead.data,
                ),
              ),
          refillPending[queue] < 0,
          pendingNextOverrideValid[queue] < 0,
        ]),
      ],
    ]);
  }
}

/// Creates a synchronous-memory-backed cached parallel-head implementation.
ParallelHeadSharedMultiQueueFunctor<LogicType>
    readyValidSynchronousCachedHeadSharedMultiQueueFunctor<
            LogicType extends Logic>({
  SynchronousMemoryFunctor payloadMemoryFunctor =
      synchronousRegisterFileFunctor,
  SynchronousMemoryFunctor linkMemoryFunctor = synchronousRegisterFileFunctor,
  int memoryReadLatency = 1,
}) =>
        ParallelHeadSharedMultiQueueFunctor(
          'synchronousCachedHeads_'
          'P${payloadMemoryFunctor.identity}_'
          'N${linkMemoryFunctor.identity}_L$memoryReadLatency',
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
              ReadyValidSynchronousCachedHeadSharedMultiQueue<LogicType>(
            clk: clk,
            reset: reset,
            flush: flush,
            enqueue: enqueue,
            dequeueRequest: dequeueRequest,
            queueCount: queueCount,
            capacity: capacity,
            payloadMemoryFunctor: payloadMemoryFunctor,
            linkMemoryFunctor: linkMemoryFunctor,
            memoryReadLatency: memoryReadLatency,
            name: name,
          ),
        );
