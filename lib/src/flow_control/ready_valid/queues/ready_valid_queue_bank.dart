// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_queue_bank.dart
// Independently readable queues behind one tagged enqueue stream.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A bank of private queues selected by one tagged enqueue stream.
///
/// Each queue has independent storage and an independently backpressured,
/// irrevocable downstream head. A blocked or full queue therefore does not
/// prevent admission to another selected queue. [storageImplementation] is
/// resolved independently for every queue, allowing the same interface to use
/// portable registers, inferred SRAM, or external memory bindings.
///
/// This component intentionally provides private storage. Use
/// `ReadyValidSharedMultiQueue` when logical queues must dynamically share one
/// physical slot pool.
/// {@category Memory}
class ReadyValidQueueBank<LogicType extends Logic> extends Module
    implements ReadyValidStorageStatus {
  /// Number of independently ordered queues.
  final int queueCount;

  /// Width required to identify every queue.
  final int queueIndexWidth;

  /// Requested storage depth for each queue.
  final List<int> storageDepths;

  /// Requested core-storage output latency.
  final int requestedStorageLatency;

  /// Number of elastic stages after each core storage implementation.
  final int outputBufferDepth;

  /// Selected implementation for every private queue.
  final ReadyValidStorageQueueFunctor<LogicType> storageImplementation;

  /// Resolved storage contract for each queue.
  final List<ReadyValidStorageQueueBinding<LogicType>> storageBindings;

  @override
  final int capacity;

  /// Pool-tagged enqueue stream.
  late final ReadyValidInterface<PoolRequest<LogicType>> enqueue;

  /// Independently visible and backpressured queue heads.
  late final List<IrrevocableReadyValidInterface<LogicType>> downstreams;

  /// Retained occupancy of each queue.
  late final List<Logic> queueOccupancies;

  /// One bit per non-empty queue.
  Logic get nonEmptyQueues => output('nonEmptyQueues');

  /// One bit per full queue.
  Logic get fullQueues => output('fullQueues');

  /// One bit per accepted downstream dequeue.
  Logic get dequeueAccepted => output('dequeueAccepted');

  @override
  Logic get occupancy => output('occupancy');

  @override
  Logic get empty => output('empty');

  @override
  Logic get full => output('full');

  /// High when a valid enqueue names no configured queue.
  Logic get invalidEnqueueQueue => output('invalidEnqueueQueue');

  /// High when a valid in-range enqueue is backpressured.
  Logic get enqueueBlocked => output('enqueueBlocked');

  /// Module clock.
  @protected
  late final Logic clk;

  /// Module reset.
  @protected
  late final Logic reset;

  /// Destructive synchronous flush shared by every queue.
  @protected
  late final Logic flush;

  /// Creates a bank of independently readable queues.
  factory ReadyValidQueueBank({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<PoolRequest<LogicType>> enqueue,
    required List<ReadyValidInterface<LogicType>> downstreams,
    required int storageDepth,
    List<int>? storageDepths,
    int requestedStorageLatency = 1,
    int outputBufferDepth = 1,
    ReadyValidStorageQueueFunctor<LogicType>? storageImplementation,
    Logic? flush,
    String name = 'ready_valid_queue_bank',
  }) {
    if (downstreams.isEmpty) {
      throw ArgumentError.value(
          downstreams, 'downstreams', 'Must not be empty.');
    }
    final resolvedDepths =
        storageDepths ?? List.filled(downstreams.length, storageDepth);
    if (resolvedDepths.length != downstreams.length ||
        resolvedDepths.any((depth) => depth < 1)) {
      throw ArgumentError.value(storageDepths, 'storageDepths',
          'Must provide one positive depth for each queue.');
    }
    if (requestedStorageLatency < 1 || outputBufferDepth < 0) {
      throw ArgumentError('requestedStorageLatency must be positive and '
          'outputBufferDepth must not be negative.');
    }
    final selectedImplementation = storageImplementation ??
        readyValidPortableStorageQueueImplementation<LogicType>();
    final bindings = [
      for (final depth in resolvedDepths)
        selectedImplementation.resolve(
          ReadyValidStorageQueueRequest(
            dataWidth: enqueue.data.data.width,
            depth: depth,
            requestedOutputLatency: requestedStorageLatency,
          ),
        ),
    ];
    return ReadyValidQueueBank<LogicType>._(
      clk: clk,
      reset: reset,
      enqueue: enqueue,
      downstreams: downstreams,
      storageDepths: resolvedDepths,
      requestedStorageLatency: requestedStorageLatency,
      outputBufferDepth: outputBufferDepth,
      storageImplementation: selectedImplementation,
      storageBindings: bindings,
      flush: flush,
      name: name,
    );
  }

  ReadyValidQueueBank._({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<PoolRequest<LogicType>> enqueue,
    required List<ReadyValidInterface<LogicType>> downstreams,
    required List<int> storageDepths,
    required this.requestedStorageLatency,
    required this.outputBufferDepth,
    required this.storageImplementation,
    required List<ReadyValidStorageQueueBinding<LogicType>> storageBindings,
    required String name,
    Logic? flush,
  })  : queueCount = downstreams.length,
        queueIndexWidth = max(1, downstreams.length.log2Ceil),
        storageDepths = List.unmodifiable(storageDepths),
        storageBindings = List.unmodifiable(storageBindings),
        capacity = storageBindings.fold(
              0,
              (total, binding) => total + binding.contract.capacity,
            ) +
            downstreams.length * outputBufferDepth,
        super(
          definitionName: 'ReadyValidQueueBank_Q${downstreams.length}_'
              'D${storageDepths.join('x')}_'
              'L${requestedStorageLatency}_B${outputBufferDepth}_'
              'S${storageImplementation.identity}_'
              '${flush == null ? 'NoFlush' : 'Flush'}_'
              '${enqueue.data.data.name}_'
              '${payloadShapesIdentity([
                enqueue.data,
                ...downstreams.map((downstream) => downstream.data)
              ])}',
          name: name,
        ) {
    if (enqueue.data.poolCount != queueCount ||
        enqueue.data.pool.width != queueIndexWidth) {
      throw ArgumentError(
          'The enqueue queue identity must select $queueCount queues.');
    }
    if (downstreams.any((downstream) => !rohdPayloadsCompatible(
        [enqueue.data.data, downstream.data],
        ignoreConstantNames: true))) {
      throw ArgumentError('Each queue output payload must be compatible with '
          'the enqueue payload.');
    }
    enqueue.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    for (var queue = 0; queue < queueCount; queue++) {
      downstreams[queue].requireConsumerComposableWith(
          ReadyValidContract.irrevocable,
          providerName: '$name queue $queue');
    }

    this.clk = addInput('clk', clk);
    this.reset = addInput('reset', reset);
    this.flush = flush == null ? Const(0) : addInput('flush', flush);
    this.enqueue = addPairInterface(
      enqueue,
      PairRole.consumer,
      uniquify: (original) => 'enqueue_$original',
    );
    this.downstreams = UnmodifiableListView([
      for (var queue = 0; queue < queueCount; queue++)
        addPairInterfaceFrom(
          IrrevocableReadyValidInterface<LogicType>(
            cloneInterfacePayload(downstreams[queue].data),
          ),
          downstreams[queue],
          PairRole.provider,
          uniquify: (original) => 'downstream_${queue}_$original',
        ),
    ]);

    final countWidth = max(1, (capacity + 1).log2Ceil);
    addOutput('nonEmptyQueues', width: queueCount);
    addOutput('fullQueues', width: queueCount);
    addOutput('dequeueAccepted', width: queueCount);
    addOutput('occupancy', width: countWidth);
    addOutput('empty');
    addOutput('full');
    addOutput('invalidEnqueueQueue');
    addOutput('enqueueBlocked');
    queueOccupancies = UnmodifiableListView([
      for (var queue = 0; queue < queueCount; queue++)
        addOutput(
          'queueOccupancy$queue',
          width: max(
              1,
              (storageBindings[queue].contract.capacity + outputBufferDepth + 1)
                  .log2Ceil),
        ),
    ]);

    final selections = [
      for (var queue = 0; queue < queueCount; queue++)
        this
            .enqueue
            .data
            .pool
            .eq(Const(queue, width: queueIndexWidth))
            .named('${name}_selected_queue_$queue'),
    ];
    final selectionValid =
        selections.rconcat().or().named('${name}_selection_valid');
    final queueInputs = [
      for (var queue = 0; queue < queueCount; queue++)
        ReadyAndValidInterface<LogicType>(
          this
              .enqueue
              .data
              .data
              .cloneTyped(name: '${name}_queue_${queue}_input'),
        ),
    ];
    final queues = [
      for (var queue = 0; queue < queueCount; queue++)
        ReadyValidStorageQueue<LogicType>(
          clk: this.clk,
          reset: this.reset,
          flush: this.flush,
          upstream: queueInputs[queue],
          downstream: this.downstreams[queue],
          storageDepth: this.storageDepths[queue],
          requestedStorageLatency: requestedStorageLatency,
          outputBufferDepth: outputBufferDepth,
          storageImplementation: storageImplementation,
          name: '${name}_queue_$queue',
        ),
    ];

    for (var queue = 0; queue < queueCount; queue++) {
      queueInputs[queue].valid <= this.enqueue.valid & selections[queue];
      queueInputs[queue].data <= this.enqueue.data.data;
      queueOccupancies[queue] <= queues[queue].occupancy;
    }

    Logic selectedReady = Const(0);
    for (var queue = queueCount - 1; queue >= 0; queue--) {
      selectedReady =
          mux(selections[queue], queueInputs[queue].ready, selectedReady);
    }
    this.enqueue.ready <= selectionValid & selectedReady;

    final nonEmptyBits = [
      for (final queue in queues) ~queue.empty,
    ];
    final fullBits = [
      for (final queue in queues) queue.full,
    ];
    final dequeueBits = [
      for (final downstream in this.downstreams) downstream.accepted,
    ];
    nonEmptyQueues <= nonEmptyBits.rconcat();
    fullQueues <= fullBits.rconcat();
    dequeueAccepted <= dequeueBits.rconcat();
    empty <= ~nonEmptyBits.rconcat().or();
    full <= fullBits.rconcat().and();
    invalidEnqueueQueue <= this.enqueue.valid & ~selectionValid;
    enqueueBlocked <= this.enqueue.valid & selectionValid & ~selectedReady;

    Logic aggregateOccupancy = Const(0, width: countWidth);
    for (final queue in queues) {
      aggregateOccupancy =
          (aggregateOccupancy + queue.occupancy.zeroExtend(countWidth))
              .named('${name}_aggregate_occupancy');
    }
    occupancy <= aggregateOccupancy;
  }
}
