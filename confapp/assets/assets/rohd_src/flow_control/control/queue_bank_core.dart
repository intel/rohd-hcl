// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// queue_bank_core.dart
// Protocol-neutral bank of independently readable private queues.
//
// 2026 December 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A protocol-neutral bank of private first-in, first-out queues that share
/// one enqueue action and are read independently.
///
/// The parent owns every action. Asserting `enqueue` while [canEnqueue] is
/// high stores `enqueueData` as the newest entry of the queue named by
/// `enqueueQueue`. Asserting bit `q` of `dequeue` while bit `q` of
/// [headValid] is high removes `heads[q]`, the oldest entry of queue `q`.
/// One entry may be stored in each cycle, and one entry may be removed from
/// every queue in the same cycle. An action offered while its condition is
/// low stores or removes nothing, so a parent may drive `enqueue` and
/// `dequeue` from a boundary's valid and ready signals.
///
/// [canEnqueue] is high when `enqueueQueue` names a configured queue, which
/// [enqueueQueueValid] reports on its own, and that queue admits an entry. A
/// parent can therefore tell an `enqueue` refused for naming no queue from
/// one refused by a queue that cannot admit it. Both conditions depend
/// combinationally on `enqueueQueue`. [canEnqueue] also depends on `flush`
/// and, where the selected queue's storage admits an entry into a slot
/// released in the same cycle, on that queue's `dequeue` bit. It never
/// depends on another queue, so a full or stalled queue does not block
/// admission to any other.
///
/// [headValid] and [heads] depend combinationally on no action. An offered
/// head is held until it is dequeued or discarded. An entry is offered no
/// sooner than the selected storage's output latency plus
/// [outputBufferDepth] cycles after it is stored.
///
/// Reset empties every queue. The optional `flush` is destructive and
/// synchronous: while it is high [canEnqueue] is low, and at the next clock
/// edge every retained entry of every queue is discarded. [headValid] is not
/// gated by `flush`, so a `dequeue` in that cycle still takes its head.
///
/// Each queue is a [StorageQueue] with its own storage, resolved from one
/// `ReadyValidStorageQueueFunctor` whose default is portable registered RTL.
/// [occupancy] and [capacity] count every retained entry of every queue,
/// including implementation-owned response slots and the output stages.
///
/// `ReadyValidQueueBank` attaches this core to ready/valid boundaries.
/// {@category Flow Control}
class QueueBank<LogicType extends Logic> extends Module {
  /// Number of independently ordered queues.
  final int queueCount;

  /// Width of `enqueueQueue`, enough to identify every queue.
  final int queueIndexWidth;

  /// Number of elastic stages after each queue's storage.
  final int outputBufferDepth;

  /// Resolved storage capacity and timing of each queue.
  final List<ReadyValidStorageQueueBinding<LogicType>> storageBindings;

  /// Number of entries requested from each queue's storage.
  List<int> get storageDepths => UnmodifiableListView(
      [for (final binding in storageBindings) binding.request.depth]);

  /// Total capacity of every queue, including storage and output stages.
  final int capacity;

  /// High when `enqueue` would store `enqueueData` in queue `enqueueQueue`.
  Logic get canEnqueue => output('canEnqueue');

  /// High when `enqueueQueue` names a configured queue.
  Logic get enqueueQueueValid => output('enqueueQueueValid');

  /// One bit per queue, high while that queue offers its oldest entry.
  Logic get headValid => output('headValid');

  /// The oldest entry of each queue, meaningful while that queue's bit of
  /// [headValid] is high.
  late final List<LogicType> heads;

  /// Number of retained entries in each queue.
  late final List<Logic> queueOccupancies;

  /// One bit per queue, high while that queue retains an entry.
  Logic get nonEmptyQueues => output('nonEmptyQueues');

  /// One bit per queue, high while that queue is at its capacity.
  Logic get fullQueues => output('fullQueues');

  /// Total number of entries retained by every queue.
  Logic get occupancy => output('occupancy');

  /// High when no queue retains an entry.
  Logic get empty => output('empty');

  /// High when every queue is at its capacity.
  Logic get full => output('full');

  /// Creates a bank with one queue for each of [storageDepths], resolving
  /// [storageImplementation] once for every queue.
  ///
  /// `enqueueQueue` is [queueIndexWidth] bits wide and `dequeue` has one bit
  /// for each queue.
  factory QueueBank({
    required Logic clk,
    required Logic reset,
    required Logic enqueue,
    required Logic enqueueQueue,
    required LogicType enqueueData,
    required Logic dequeue,
    required List<int> storageDepths,
    int requestedStorageLatency = 1,
    int outputBufferDepth = 1,
    ReadyValidStorageQueueFunctor<LogicType>? storageImplementation,
    Logic? flush,
    String name = 'queue_bank',
  }) {
    if (storageDepths.isEmpty || storageDepths.any((depth) => depth < 1)) {
      throw ArgumentError.value(storageDepths, 'storageDepths',
          'Must provide one positive depth for each queue.');
    }
    if (requestedStorageLatency < 1 || outputBufferDepth < 0) {
      throw ArgumentError('requestedStorageLatency must be positive and '
          'outputBufferDepth must not be negative.');
    }
    final selectedStorage = storageImplementation ??
        readyValidPortableStorageQueueImplementation<LogicType>();
    return QueueBank<LogicType>.fromBindings(
      clk: clk,
      reset: reset,
      enqueue: enqueue,
      enqueueQueue: enqueueQueue,
      enqueueData: enqueueData,
      dequeue: dequeue,
      storageBindings: [
        for (final depth in storageDepths)
          selectedStorage.resolve(ReadyValidStorageQueueRequest(
              dataWidth: enqueueData.width,
              depth: depth,
              requestedOutputLatency: requestedStorageLatency)),
      ],
      outputBufferDepth: outputBufferDepth,
      flush: flush,
      name: name,
    );
  }

  /// Creates a bank with one queue for each of [storageBindings], which a
  /// parent has already resolved for the width of `enqueueData`.
  QueueBank.fromBindings({
    required Logic clk,
    required Logic reset,
    required Logic enqueue,
    required Logic enqueueQueue,
    required LogicType enqueueData,
    required Logic dequeue,
    required List<ReadyValidStorageQueueBinding<LogicType>> storageBindings,
    this.outputBufferDepth = 1,
    Logic? flush,
    super.name = 'queue_bank',
  })  : queueCount = storageBindings.length,
        queueIndexWidth = max(1, storageBindings.length.log2Ceil),
        storageBindings = List.unmodifiable(storageBindings),
        capacity = storageBindings.fold(
            0,
            (total, binding) =>
                total + binding.contract.capacity + outputBufferDepth),
        super(
          definitionName: _definitionName(
            storageBindings,
            outputBufferDepth: outputBufferDepth,
            hasFlush: flush != null,
            payload: enqueueData,
          ),
        ) {
    if (queueCount == 0) {
      throw ArgumentError.value(
          storageBindings, 'storageBindings', 'Must not be empty.');
    }
    if (outputBufferDepth < 0) {
      throw ArgumentError.value(
          outputBufferDepth, 'outputBufferDepth', 'Must not be negative.');
    }
    if (storageBindings
        .any((binding) => binding.request.dataWidth != enqueueData.width)) {
      throw ArgumentError('Every storage binding must be resolved for the '
          'width of enqueueData.');
    }
    if (enqueueQueue.width != queueIndexWidth) {
      throw ArgumentError.value(enqueueQueue, 'enqueueQueue',
          'Must be $queueIndexWidth bits to select $queueCount queues.');
    }
    if (dequeue.width != queueCount) {
      throw ArgumentError.value(
          dequeue, 'dequeue', 'Must have one bit for each queue.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localFlush = flush == null ? null : addInput('flush', flush);
    final localEnqueue = addInput('enqueue', enqueue);
    final localQueue =
        addInput('enqueueQueue', enqueueQueue, width: queueIndexWidth);
    final localData = addTypedInput('enqueueData', enqueueData);
    final localDequeue = addInput('dequeue', dequeue, width: queueCount);
    addOutput('canEnqueue');
    addOutput('enqueueQueueValid');
    addOutput('headValid', width: queueCount);
    heads = UnmodifiableListView([
      for (var queue = 0; queue < queueCount; queue++)
        addTypedPayloadOutput(this, 'head$queue', localData),
    ]);
    final countWidth = max(1, (capacity + 1).log2Ceil);
    addOutput('nonEmptyQueues', width: queueCount);
    addOutput('fullQueues', width: queueCount);
    addOutput('occupancy', width: countWidth);
    addOutput('empty');
    addOutput('full');

    final selections = [
      for (var queue = 0; queue < queueCount; queue++)
        localQueue
            .eq(Const(queue, width: queueIndexWidth))
            .named('${name}_selected_queue_$queue'),
    ];
    final selectionValid =
        selections.rconcat().or().named('${name}_selection_valid');
    final queueEnqueues = [
      for (var queue = 0; queue < queueCount; queue++)
        Logic(name: '${name}_queue_${queue}_enqueue'),
    ];
    final queues = [
      for (var queue = 0; queue < queueCount; queue++)
        StorageQueue<LogicType>.fromBinding(
          clk: localClk,
          reset: localReset,
          flush: localFlush,
          enqueue: queueEnqueues[queue],
          enqueueData: localData,
          dequeue: localDequeue[queue],
          storageBinding: this.storageBindings[queue],
          outputBufferDepth: outputBufferDepth,
          name: '${name}_queue_$queue',
        ),
    ];
    queueOccupancies = UnmodifiableListView([
      for (var queue = 0; queue < queueCount; queue++)
        addOutput('queueOccupancy$queue', width: queues[queue].occupancy.width)
          ..gets(queues[queue].occupancy),
    ]);

    Logic selectedCanEnqueue = Const(0);
    for (var queue = queueCount - 1; queue >= 0; queue--) {
      // Gating with the queue's own condition keeps an unknown selection
      // from reaching the storage of a queue that cannot admit an entry.
      queueEnqueues[queue] <=
          localEnqueue & selections[queue] & queues[queue].canEnqueue;
      heads[queue] <= queues[queue].head;
      selectedCanEnqueue =
          mux(selections[queue], queues[queue].canEnqueue, selectedCanEnqueue);
    }
    enqueueQueueValid <= selectionValid;
    canEnqueue <= selectionValid & selectedCanEnqueue;
    headValid <= [for (final queue in queues) queue.headValid].rconcat();

    final nonEmptyBits = [for (final queue in queues) ~queue.empty];
    final fullBits = [for (final queue in queues) queue.full];
    nonEmptyQueues <= nonEmptyBits.rconcat();
    fullQueues <= fullBits.rconcat();
    empty <= ~nonEmptyBits.rconcat().or();
    full <= fullBits.rconcat().and();

    Logic aggregateOccupancy = Const(0, width: countWidth);
    for (final queue in queues) {
      aggregateOccupancy =
          (aggregateOccupancy + queue.occupancy.zeroExtend(countWidth))
              .named('${name}_aggregate_occupancy');
    }
    occupancy <= aggregateOccupancy;
  }

  static String _definitionName(
    List<ReadyValidStorageQueueBinding<Logic>> bindings, {
    required int outputBufferDepth,
    required bool hasFlush,
    required Logic payload,
  }) {
    // Queues usually share one latency and implementation, named once.
    String perQueue(Iterable<Object> values, String separator) =>
        values.toSet().length == 1 ? '${values.first}' : values.join(separator);
    final depths = bindings.map((binding) => binding.request.depth);
    final latencies =
        bindings.map((binding) => binding.request.requestedOutputLatency);
    final identities = bindings.map((binding) => binding.identity);
    return 'QueueBank_Q${bindings.length}_D${depths.join('x')}_'
        'L${perQueue(latencies, 'x')}_B${outputBufferDepth}_'
        'S${perQueue(identities, '_')}_'
        '${hasFlush ? 'Flush' : 'NoFlush'}_'
        '${payloadShapesIdentity([payload])}';
  }
}
