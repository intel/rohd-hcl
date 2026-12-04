// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_shared_multi_queue.dart
// Register-backed shared-capacity logical queues.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/ready_valid_pool_request.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/queues/ready_valid_storage_status.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/allocation/shared_multi_queue_core.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Common ready/valid contract for shared-capacity logical queues.
abstract interface class SharedMultiQueue<LogicType extends Logic>
    implements ReadyValidStorageStatus {
  /// Number of independently ordered logical queues.
  int get queueCount;

  /// Width required to identify every logical queue.
  int get queueIndexWidth;

  /// Pool-tagged stream adding items to logical queues.
  ReadyValidInterface<PoolRequest<LogicType>> get enqueue;

  /// Stream requesting removal from one selected logical queue.
  ReadyValidInterface<Logic> get dequeueRequest;

  /// Irrevocable stream returning requested items and their queue identities.
  IrrevocableReadyValidInterface<PoolRequest<LogicType>> get dequeueResponse;

  /// Number of retained items in each logical queue.
  List<Logic> get queueOccupancies;

  /// One bit per non-empty logical queue.
  Logic get nonEmptyQueues;

  /// Number of physical slots available for enqueue.
  Logic get availableCount;
}

/// Builds one shared multi-queue implementation.
typedef SharedMultiQueueBuilder<LogicType extends Logic>
    = SharedMultiQueue<LogicType> Function({
  required Logic clk,
  required Logic reset,
  required Logic flush,
  required ReadyValidInterface<PoolRequest<LogicType>> enqueue,
  required ReadyValidInterface<Logic> dequeueRequest,
  required ReadyValidInterface<PoolRequest<LogicType>> dequeueResponse,
  required int queueCount,
  required int capacity,
  required String name,
});

/// Late-bound implementation of a shared multi-queue.
class SharedMultiQueueFunctor<LogicType extends Logic> {
  // The public call boundary retains the payload type and its runtime check.
  // ignore: unsafe_variance
  final SharedMultiQueueBuilder<LogicType> _build;

  /// Stable SystemVerilog-safe implementation identity.
  final String identity;

  /// Creates a named shared multi-queue implementation functor.
  const SharedMultiQueueFunctor(this.identity, this._build);

  /// Instantiates the selected shared multi-queue implementation.
  SharedMultiQueue<LogicType> call({
    required Logic clk,
    required Logic reset,
    required Logic flush,
    required ReadyValidInterface<PoolRequest<LogicType>> enqueue,
    required ReadyValidInterface<Logic> dequeueRequest,
    required ReadyValidInterface<PoolRequest<LogicType>> dequeueResponse,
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
        dequeueResponse: dequeueResponse,
        queueCount: queueCount,
        capacity: capacity,
        name: name,
      );
}

/// Several ordered logical queues sharing one physical register-backed pool.
///
/// [enqueue] carries a queue identity with each payload. [dequeueRequest]
/// selects one queue and is accepted only when that queue is non-empty and the
/// response stage can retain its head. The corresponding [dequeueResponse]
/// arrives one cycle later and remains stable under backpressure.
///
/// Payload slots are dynamically allocated across queues. Per-queue head,
/// tail, and occupancy state plus one next-slot link per physical slot preserve
/// ordering. A slot released by an accepted dequeue is eligible for an accepted
/// enqueue on the same edge, including while the pool is otherwise full.
///
/// [flush] blocks new enqueue and dequeue requests and clears the queues and
/// response stage on the active edge. An already presented response remains
/// visible until that edge.
///
/// This is the ready/valid shell for [SharedMultiQueueCore], which owns the
/// queues and the response stage.
/// {@category Memory}
class ReadyValidSharedMultiQueue<LogicType extends Logic> extends Module
    implements SharedMultiQueue<LogicType> {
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
  late final IrrevocableReadyValidInterface<PoolRequest<LogicType>>
      dequeueResponse;

  @override
  late final List<Logic> queueOccupancies;

  @override
  Logic get nonEmptyQueues => output('nonEmptyQueues');

  @override
  Logic get occupancy => output('occupancy');

  @override
  Logic get availableCount => output('availableCount');

  @override
  Logic get empty => output('empty');

  @override
  Logic get full => output('full');

  /// High when a valid enqueue names a queue outside [queueCount].
  Logic get invalidEnqueueQueue => output('invalidEnqueueQueue');

  /// High when a valid dequeue request names a queue outside [queueCount].
  Logic get invalidDequeueQueue => output('invalidDequeueQueue');

  /// High when a valid dequeue request selects an empty queue.
  Logic get dequeueEmpty => output('dequeueEmpty');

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

  /// Creates register-backed shared-capacity logical queues.
  ReadyValidSharedMultiQueue({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<PoolRequest<LogicType>> enqueue,
    required ReadyValidInterface<Logic> dequeueRequest,
    required ReadyValidInterface<PoolRequest<LogicType>> dequeueResponse,
    required this.queueCount,
    required this.capacity,
    Logic? flush,
    super.name = 'ready_valid_shared_multi_queue',
  })  : queueIndexWidth = max(1, queueCount.log2Ceil),
        slotIndexWidth = max(1, capacity.log2Ceil),
        super(
          definitionName: 'ReadyValidSharedMultiQueue_Q${queueCount}_'
              'C${capacity}_${flush == null ? 'NoFlush' : 'Flush'}_'
              '${enqueue.data.data.name}_'
              '${payloadShapesIdentity([enqueue.data, dequeueResponse.data])}',
        ) {
    if (dequeueResponse.data.poolCount != queueCount ||
        dequeueResponse.data.pool.width != queueIndexWidth) {
      throw ArgumentError(
          'Every queue identity must select exactly $queueCount queues.');
    }
    if (!rohdPayloadsCompatible([enqueue.data.data, dequeueResponse.data.data],
        ignoreConstantNames: true)) {
      throw ArgumentError('Enqueue and dequeue payloads must be compatible.');
    }
    enqueue.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    dequeueRequest.requireProviderComposableWith(
        ReadyValidContract.readyAndValid,
        consumerName: name);
    dequeueResponse.requireConsumerComposableWith(
        ReadyValidContract.irrevocable,
        providerName: name);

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
    this.dequeueResponse = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<PoolRequest<LogicType>>(
          dequeueResponse.data.cloneTyped()),
      dequeueResponse,
      PairRole.provider,
      uniquify: (original) => 'dequeueResponse_$original',
    );

    final enqueueAction = Logic(name: '${name}_enqueue');
    final enqueueData = cloneTypedPayload(this.enqueue.data);
    final dequeueAction = Logic(name: '${name}_dequeue');
    final dequeueQueue = cloneInterfacePayload(this.dequeueRequest.data);
    final consumeResponse = Logic(name: '${name}_consume_response');
    final egress = ReadyValidEgressAttachmentPolicy<PoolRequest<LogicType>>(
      coreGatesTransfer: true,
    );
    final core = SharedMultiQueueCore<LogicType>(
      clk: this.clk,
      reset: this.reset,
      enqueue: enqueueAction,
      enqueueData: enqueueData,
      dequeue: dequeueAction,
      dequeueQueue: dequeueQueue,
      queueCount: queueCount,
      capacity: capacity,
      consumeResponse:
          egress.transferControl(consumeResponse, name: 'consumeResponse'),
      flush: flush == null ? null : this.flush,
      name: '${name}_core',
    );

    ReadyValidIngressAttachmentPolicy<PoolRequest<LogicType>>(
      supportsSameCycleReplacement: true,
      coreGatesAccept: true,
    ).attach(
      upstream: this.enqueue,
      canAccept: core.canEnqueue,
      accept: enqueueAction,
      payload: enqueueData,
    );
    ReadyValidIngressAttachmentPolicy<Logic>(
      supportsSameCycleReplacement: true,
      coreGatesAccept: true,
    ).attach(
      upstream: this.dequeueRequest,
      canAccept: core.canDequeue,
      accept: dequeueAction,
      payload: dequeueQueue,
    );
    final offer = cloneTypedPayload(this.dequeueResponse.data);
    connectPackedPayload(offer.data, core.response.data.packed);
    offer.pool <= core.response.pool;
    egress.attach(
      downstream: this.dequeueResponse,
      offerValid: core.responseValid,
      payload: offer,
      transfer: consumeResponse,
    );

    addOutput('nonEmptyQueues', width: queueCount) <= core.nonEmptyQueues;
    addOutput('occupancy', width: core.occupancy.width) <= core.occupancy;
    addOutput('availableCount', width: core.availableCount.width) <=
        core.availableCount;
    addOutput('empty') <= core.empty;
    addOutput('full') <= core.full;
    addOutput('invalidEnqueueQueue') <= core.invalidEnqueueQueue;
    addOutput('invalidDequeueQueue') <= core.invalidDequeueQueue;
    addOutput('dequeueEmpty') <= core.dequeueEmpty;
    addOutput('capacityExhausted') <= core.capacityExhausted;
    queueOccupancies = UnmodifiableListView([
      for (var queue = 0; queue < queueCount; queue++)
        addOutput('queueOccupancy$queue',
            width: core.queueOccupancies[queue].width)
          ..gets(core.queueOccupancies[queue]),
    ]);
  }
}

/// Creates the portable register-backed shared multi-queue functor.
SharedMultiQueueFunctor<LogicType>
    readyValidSharedMultiQueueFunctor<LogicType extends Logic>() =>
        SharedMultiQueueFunctor(
          'registerLinked',
          ({
            required clk,
            required reset,
            required flush,
            required enqueue,
            required dequeueRequest,
            required dequeueResponse,
            required queueCount,
            required capacity,
            required name,
          }) =>
              ReadyValidSharedMultiQueue<LogicType>(
            clk: clk,
            reset: reset,
            flush: flush,
            enqueue: enqueue,
            dequeueRequest: dequeueRequest,
            dequeueResponse: dequeueResponse,
            queueCount: queueCount,
            capacity: capacity,
            name: name,
          ),
        );
