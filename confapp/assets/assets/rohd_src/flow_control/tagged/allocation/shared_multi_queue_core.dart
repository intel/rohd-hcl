// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// shared_multi_queue_core.dart
// Protocol-neutral logical queues sharing one register-backed slot pool.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/buffers/ready_valid_register.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/ready_valid_pool_request.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/allocation/ready_valid_index_pool.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/allocation/tag_release.dart';
import 'package:rohd_hcl/src/static_or_runtime_control.dart';

/// Several ordered logical queues sharing one register-backed slot pool.
///
/// The parent drives one-bit actions, and each is taken only while its
/// condition is high. `enqueue` appends the data of `enqueueData` to the
/// queue named by its pool field while [canEnqueue] is high: the queue index
/// is in range and a slot is free. `dequeue` removes the head of the queue
/// named by `dequeueQueue` while [canDequeue] is high: the index is in range,
/// that queue is not empty, and the response stage can take its head. The
/// removed item and its queue index are presented on [response], with
/// [responseValid], after the next edge.
///
/// Omitting `consumeResponse`, or fixing it true, declares a scheduled
/// consumer that takes every response in the cycle it is presented. The core
/// then generates neither that input nor the logic that holds a response,
/// and [canDequeue] does not depend on the response stage. With a runtime
/// `consumeResponse`, a response is held unchanged until that action is
/// asserted while [responseValid] is high. [canDequeue] is then low while a
/// response is held, unless that response is taken in the same cycle, so it
/// depends combinationally on `consumeResponse`.
///
/// A taken dequeue releases its slot on the same edge, where it can fund an
/// enqueue into an otherwise full pool. [canEnqueue] therefore depends
/// combinationally on `dequeue`, `dequeueQueue`, and a runtime
/// `consumeResponse`. An enqueue and a dequeue of the same queue may be taken
/// together: the old head leaves and the new item joins the tail. Nothing
/// bypasses storage, so an enqueue cannot fund a dequeue of an empty queue.
///
/// Payload slots are allocated dynamically across the queues. Per-queue
/// head, tail, and occupancy state, plus one next-slot link per slot,
/// preserve the order within each queue.
///
/// Synchronous `reset` and the optional destructive `flush` empty every
/// queue, free every slot, and clear the response stage. While `flush` is
/// high, [canEnqueue] and [canDequeue] are low. An already presented response
/// remains visible until the flush edge.
/// {@category Flow Control}
class SharedMultiQueueCore<LogicType extends Logic> extends Module {
  /// Number of independently ordered logical queues.
  final int queueCount;

  /// Number of payload slots shared by all queues.
  final int capacity;

  /// Width required to identify every logical queue.
  final int queueIndexWidth;

  /// Width required to identify every physical slot.
  final int slotIndexWidth;

  /// Whether a response is held until a runtime `consumeResponse`.
  final bool retainsResponse;

  /// High when the offered queue index is in range and a slot is free.
  Logic get canEnqueue => output('canEnqueue');

  /// High when the selected queue can give its head to the response stage.
  Logic get canDequeue => output('canDequeue');

  /// High while [response] presents a dequeued item.
  Logic get responseValid => output('responseValid');

  /// Dequeued item and its queue index, meaningful while [responseValid] is
  /// high.
  late final PoolRequest<LogicType> response;

  /// Number of retained items in each logical queue.
  late final List<Logic> queueOccupancies;

  /// One bit per non-empty logical queue.
  Logic get nonEmptyQueues => output('nonEmptyQueues');

  /// Number of occupied slots, excluding a presented response.
  Logic get occupancy => output('occupancy');

  /// Number of slots available for enqueue.
  Logic get availableCount => output('availableCount');

  /// High when no slot is occupied.
  Logic get empty => output('empty');

  /// High when no slot is free, before any same-edge release.
  Logic get full => output('full');

  /// High when an offered enqueue names a queue outside [queueCount].
  Logic get invalidEnqueueQueue => output('invalidEnqueueQueue');

  /// High when an offered dequeue names a queue outside [queueCount].
  Logic get invalidDequeueQueue => output('invalidDequeueQueue');

  /// High when an offered in-range dequeue selects an empty queue.
  Logic get dequeueEmpty => output('dequeueEmpty');

  /// High when an offered in-range enqueue cannot acquire a slot.
  Logic get capacityExhausted => output('capacityExhausted');

  /// Creates shared-capacity logical queues driven by explicit actions.
  SharedMultiQueueCore({
    required Logic clk,
    required Logic reset,
    required Logic enqueue,
    required PoolRequest<LogicType> enqueueData,
    required Logic dequeue,
    required Logic dequeueQueue,
    required this.queueCount,
    required this.capacity,
    StaticOrRuntimeParameter? consumeResponse,
    Logic? flush,
    super.name = 'shared_multi_queue_core',
  })  : queueIndexWidth = max(1, queueCount.log2Ceil),
        slotIndexWidth = max(1, capacity.log2Ceil),
        retainsResponse = transferIsRetained(consumeResponse),
        super(
          definitionName: 'SharedMultiQueueCore_Q${queueCount}_C${capacity}_'
              '${flush == null ? 'NoFlush' : 'Flush'}_'
              '${payloadShapeIdentity(enqueueData)}'
              '${scheduledTransferSuffix(consumeResponse, 'Scheduled')}',
        ) {
    if (queueCount < 1 || capacity < 1) {
      throw ArgumentError('queueCount and capacity must be positive.');
    }
    if (enqueueData.poolCount != queueCount ||
        enqueueData.pool.width != queueIndexWidth ||
        dequeueQueue.width != queueIndexWidth) {
      throw ArgumentError(
          'Every queue identity must select exactly $queueCount queues.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localFlush = flush == null ? Const(0) : addInput('flush', flush);
    final localEnqueue = addInput('enqueue', enqueue);
    final localEnqueueData = addTypedInput('enqueueData', enqueueData);
    final localDequeue = addInput('dequeue', dequeue);
    final localDequeueQueue =
        addInput('dequeueQueue', dequeueQueue, width: queueIndexWidth);
    // Null for a scheduled consumer, which generates no retention below.
    final localConsumeResponse =
        resolveTransferControl(consumeResponse, name: 'consumeResponse')
            .getRuntimeInput(this);

    final countWidth = max(1, (capacity + 1).log2Ceil);
    addOutput('canEnqueue');
    addOutput('canDequeue');
    addOutput('responseValid');
    response = addTypedPayloadOutput(this, 'response', localEnqueueData);
    addOutput('nonEmptyQueues', width: queueCount);
    addOutput('occupancy', width: countWidth);
    addOutput('availableCount', width: countWidth);
    addOutput('empty');
    addOutput('full');
    addOutput('invalidEnqueueQueue');
    addOutput('invalidDequeueQueue');
    addOutput('dequeueEmpty');
    addOutput('capacityExhausted');
    queueOccupancies = UnmodifiableListView([
      for (var queue = 0; queue < queueCount; queue++)
        addOutput('queueOccupancy$queue', width: countWidth),
    ]);

    final storageReset =
        (localReset | localFlush).named('${name}_storage_reset');
    final heads = List.generate(queueCount,
        (queue) => Logic(name: '${name}_head_$queue', width: slotIndexWidth));
    final tails = List.generate(queueCount,
        (queue) => Logic(name: '${name}_tail_$queue', width: slotIndexWidth));
    final counts = List.generate(queueCount,
        (queue) => Logic(name: '${name}_count_$queue', width: countWidth));
    final payloads = List.generate(
        capacity,
        (slot) =>
            localEnqueueData.data.cloneTyped(name: '${name}_payload_$slot'));
    final nextSlots = List.generate(capacity,
        (slot) => Logic(name: '${name}_next_$slot', width: slotIndexWidth));

    final enqueueSelections = List.generate(
        queueCount,
        (queue) => localEnqueueData.pool
            .eq(Const(queue, width: queueIndexWidth))
            .named('${name}_enqueue_queue_$queue'));
    final dequeueSelections = List.generate(
        queueCount,
        (queue) => localDequeueQueue
            .eq(Const(queue, width: queueIndexWidth))
            .named('${name}_dequeue_queue_$queue'));
    final enqueueQueueValid =
        enqueueSelections.rconcat().or().named('${name}_enqueue_queue_valid');
    final dequeueQueueValid =
        dequeueSelections.rconcat().or().named('${name}_dequeue_queue_valid');

    Logic selectedHead = Const(0, width: slotIndexWidth);
    Logic selectedCount = Const(0, width: countWidth);
    for (var queue = queueCount - 1; queue >= 0; queue--) {
      selectedHead = mux(dequeueSelections[queue], heads[queue], selectedHead);
      selectedCount =
          mux(dequeueSelections[queue], counts[queue], selectedCount);
    }
    Logic selectedPayload = Const(0, width: localEnqueueData.data.width);
    Logic selectedNext = Const(0, width: slotIndexWidth);
    for (var slot = capacity - 1; slot >= 0; slot--) {
      selectedPayload =
          mux(selectedHead.eq(slot), payloads[slot], selectedPayload);
      selectedNext = mux(selectedHead.eq(slot), nextSlots[slot], selectedNext);
    }

    final selectedQueueNonEmpty =
        selectedCount.neq(0).named('${name}_selected_queue_non_empty');
    final dequeueEligible =
        dequeueQueueValid & selectedQueueNonEmpty & ~localFlush;
    final selectedResponse =
        localEnqueueData.cloneTyped(name: '${name}_response');
    selectedResponse.data <= selectedPayload;
    selectedResponse.pool <= localDequeueQueue;
    final dequeueAccepted =
        (canDequeue & localDequeue).named('${name}_dequeue_accepted');
    if (localConsumeResponse == null) {
      canDequeue <= dequeueEligible;
      final presentedResponse =
          localEnqueueData.cloneTyped(name: '${name}_presented_response');
      Sequential(localClk, reset: storageReset, resetValues: {
        responseValid: 0
      }, [
        If(dequeueAccepted, then: [presentedResponse < selectedResponse]),
        responseValid < dequeueAccepted,
      ]);
      response <= presentedResponse;
    } else {
      // The retaining stage is built on handshakes, so the dequeue and the
      // consuming action are each presented to it as one side of a handshake.
      final stageInput =
          ReadyAndValidInterface<PoolRequest<LogicType>>(selectedResponse);
      final stageOutput =
          IrrevocableReadyValidInterface<PoolRequest<LogicType>>(
              localEnqueueData.cloneTyped(name: '${name}_retained_response'));
      ReadyValidRegister<PoolRequest<LogicType>>(
        clk: localClk,
        reset: storageReset,
        upstream: stageInput,
        downstream: stageOutput,
        name: '${name}_response_register',
      );
      stageInput.valid <= localDequeue & dequeueEligible;
      canDequeue <= dequeueEligible & stageInput.ready;
      responseValid <= stageOutput.valid;
      response <= stageOutput.data;
      stageOutput.ready <= localConsumeResponse;
    }

    // The slot pool is built on handshakes as well: a taken dequeue is its
    // release, and an in-range enqueue is the consumer of its allocation.
    final slotAllocation = IrrevocableReadyValidInterface<Logic>(
        Logic(name: '${name}_allocated_slot', width: slotIndexWidth));
    final slotRelease = ReadyAndValidInterface<TagRelease>(
        TagRelease(tagWidth: slotIndexWidth, name: '${name}_slot_release'));
    final allocator = ReadyValidIndexPool(
      clk: localClk,
      reset: storageReset,
      allocation: slotAllocation,
      release: slotRelease,
      capacity: capacity,
      name: '${name}_slot_allocator',
    );
    slotRelease.valid <= dequeueAccepted;
    slotRelease.data.tag <= selectedHead;
    final enqueueEligible = enqueueQueueValid & ~localFlush;
    slotAllocation.ready <= localEnqueue & enqueueEligible;
    canEnqueue <= enqueueEligible & slotAllocation.valid;
    final enqueueAccepted =
        (canEnqueue & localEnqueue).named('${name}_enqueue_accepted');

    occupancy <= allocator.allocatedCount;
    availableCount <= allocator.availableCount;
    empty <= allocator.allocatedCount.eq(0);
    full <= allocator.exhausted;
    nonEmptyQueues <=
        counts.map((count) => count.neq(0)).toList(growable: false).rconcat();
    for (var queue = 0; queue < queueCount; queue++) {
      queueOccupancies[queue] <= counts[queue];
    }
    invalidEnqueueQueue <= localEnqueue & ~enqueueQueueValid;
    invalidDequeueQueue <= localDequeue & ~dequeueQueueValid;
    dequeueEmpty <= localDequeue & dequeueQueueValid & ~selectedQueueNonEmpty;
    capacityExhausted <=
        localEnqueue & enqueueQueueValid & ~slotAllocation.valid;

    final enqueueToQueue = List.generate(
        queueCount,
        (queue) => (enqueueAccepted & enqueueSelections[queue])
            .named('${name}_enqueue_to_$queue'));
    final dequeueFromQueue = List.generate(
        queueCount,
        (queue) => (dequeueAccepted & dequeueSelections[queue])
            .named('${name}_dequeue_from_$queue'));
    final appendToQueue = List.generate(
        queueCount,
        (queue) => (enqueueToQueue[queue] &
                counts[queue].neq(0) &
                ~(dequeueFromQueue[queue] & counts[queue].eq(1)))
            .named('${name}_append_to_$queue'));

    Sequential(localClk, reset: storageReset, resetValues: {
      for (final head in heads) head: 0,
      for (final tail in tails) tail: 0,
      for (final count in counts) count: 0,
    }, [
      for (var slot = 0; slot < capacity; slot++) ...[
        If(enqueueAccepted & slotAllocation.data.eq(slot), then: [
          payloads[slot] < localEnqueueData.data,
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
          ], orElse: [
            heads[queue] < selectedNext,
            tails[queue] < slotAllocation.data,
          ]),
        ], orElse: [
          If(enqueueToQueue[queue], then: [
            If(counts[queue].eq(0), then: [
              heads[queue] < slotAllocation.data,
            ]),
            tails[queue] < slotAllocation.data,
            counts[queue] < counts[queue] + 1,
          ]),
          If(dequeueFromQueue[queue], then: [
            If(counts[queue].eq(1), then: [
              heads[queue] < 0,
              tails[queue] < 0,
            ], orElse: [
              heads[queue] < selectedNext,
            ]),
            counts[queue] < counts[queue] - 1,
          ]),
        ]),
    ]);
  }
}
