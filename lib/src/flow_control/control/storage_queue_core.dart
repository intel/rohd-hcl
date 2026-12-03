// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// storage_queue_core.dart
// Protocol-neutral queue with a late-bound storage implementation.
//
// 2026 December 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A protocol-neutral first-in, first-out queue with late-bound storage and
/// optional output staging.
///
/// The parent owns both actions. Asserting `enqueue` while [canEnqueue] is
/// high stores `enqueueData` as the newest entry. Asserting `dequeue` while
/// [headValid] is high removes [head], the oldest entry. One entry may be
/// stored and one removed in each cycle. An action offered while its
/// condition is low stores or removes nothing, so a parent may drive
/// `enqueue` and `dequeue` from a boundary's valid and ready signals.
///
/// [headValid] and [head] depend combinationally on neither action. An
/// offered [head] is held until it is dequeued or discarded. There is no
/// empty-queue bypass: an entry is offered no sooner than
/// [minimumOutputLatency] cycles after it is stored. [canEnqueue] is the
/// selected storage's admission condition. It depends combinationally on
/// `flush` and, where the storage admits an entry into a slot released in the
/// same cycle, as the default register storage does when full, on `dequeue`.
/// It may be low before [full] is reached when an implementation-owned
/// response slot is unoccupied.
///
/// Reset empties the queue. The optional `flush` is destructive and
/// synchronous: while it is high [canEnqueue] is low, and at the next clock
/// edge every retained entry is discarded. [headValid] is not gated by
/// `flush`, so a `dequeue` in that cycle still takes [head].
///
/// The storage is selected by a `ReadyValidStorageQueueFunctor`, whose
/// default is portable registered RTL, and is followed by [outputBufferDepth]
/// elastic stages. The storage and those stages receive each action as one
/// side of their own handshake, which is what gates it. [occupancy] and
/// [capacity] count every retained entry, including implementation-owned
/// response slots and the output stages; the watermarks apply to that total.
///
/// `ReadyValidStorageQueue` attaches this core to ready/valid boundaries.
/// {@category Flow Control}
class StorageQueue<LogicType extends Logic> extends Module {
  /// Number of entries requested from the storage implementation.
  final int storageDepth;

  /// Output latency requested from the storage implementation.
  final int requestedStorageLatency;

  /// Number of elastic stages after the storage.
  final int outputBufferDepth;

  /// Resolved storage capacity and timing.
  final ReadyValidStorageQueueBinding<LogicType> storageBinding;

  /// Selected storage implementation.
  ReadyValidStorageQueueFunctor<LogicType> get storageImplementation =>
      storageBinding.implementation;

  /// Minimum taken-enqueue to offered-head latency without a stalled head.
  int get minimumOutputLatency =>
      storageBinding.contract.minimumOutputLatency + outputBufferDepth;

  /// Total capacity, including the storage and the output stages.
  final int capacity;

  /// Occupancy at or above this value asserts [almostFull].
  final int almostFullThreshold;

  /// Occupancy at or below this value asserts [almostEmpty].
  final int almostEmptyThreshold;

  /// High when `enqueue` would store `enqueueData`.
  Logic get canEnqueue => output('canEnqueue');

  /// High while [head] offers the oldest entry.
  Logic get headValid => output('headValid');

  /// The oldest entry, meaningful while [headValid] is high.
  late final LogicType head;

  /// Total number of retained entries.
  Logic get occupancy => output('occupancy');

  /// High when no entry is retained.
  Logic get empty => output('empty');

  /// High when [occupancy] equals [capacity].
  Logic get full => output('full');

  /// High when [occupancy] is at least [almostFullThreshold].
  Logic get almostFull => output('almostFull');

  /// High when [occupancy] is at most [almostEmptyThreshold].
  Logic get almostEmpty => output('almostEmpty');

  /// Creates a queue driven by `enqueue` and `dequeue` actions, resolving
  /// [storageImplementation] for [storageDepth] entries of `enqueueData`.
  factory StorageQueue({
    required Logic clk,
    required Logic reset,
    required Logic enqueue,
    required LogicType enqueueData,
    required Logic dequeue,
    required int storageDepth,
    int requestedStorageLatency = 1,
    int outputBufferDepth = 1,
    ReadyValidStorageQueueFunctor<LogicType>? storageImplementation,
    int? almostFullThreshold,
    int? almostEmptyThreshold,
    Logic? flush,
    String name = 'storage_queue',
  }) {
    if (storageDepth < 1 ||
        requestedStorageLatency < 1 ||
        outputBufferDepth < 0) {
      throw ArgumentError('storageDepth and requestedStorageLatency must be '
          'positive; outputBufferDepth must not be negative.');
    }
    final selectedStorage = storageImplementation ??
        readyValidPortableStorageQueueImplementation<LogicType>();
    return StorageQueue<LogicType>.fromBinding(
      clk: clk,
      reset: reset,
      enqueue: enqueue,
      enqueueData: enqueueData,
      dequeue: dequeue,
      storageBinding: selectedStorage.resolve(ReadyValidStorageQueueRequest(
          dataWidth: enqueueData.width,
          depth: storageDepth,
          requestedOutputLatency: requestedStorageLatency)),
      outputBufferDepth: outputBufferDepth,
      almostFullThreshold: almostFullThreshold,
      almostEmptyThreshold: almostEmptyThreshold,
      flush: flush,
      name: name,
    );
  }

  /// Creates a queue from a storage implementation that a parent has already
  /// resolved for the width of `enqueueData`.
  ///
  /// [storageDepth] and [requestedStorageLatency] are those of the request
  /// from which [storageBinding] was resolved.
  StorageQueue.fromBinding({
    required Logic clk,
    required Logic reset,
    required Logic enqueue,
    required LogicType enqueueData,
    required Logic dequeue,
    required this.storageBinding,
    this.outputBufferDepth = 1,
    int? almostFullThreshold,
    int? almostEmptyThreshold,
    Logic? flush,
    super.name = 'storage_queue',
  })  : storageDepth = storageBinding.request.depth,
        requestedStorageLatency = storageBinding.request.requestedOutputLatency,
        capacity = storageBinding.contract.capacity + outputBufferDepth,
        almostFullThreshold = almostFullThreshold ??
            storageBinding.contract.capacity + outputBufferDepth,
        almostEmptyThreshold = almostEmptyThreshold ?? 0,
        super(
          definitionName: _definitionName(
            storageBinding,
            outputBufferDepth: outputBufferDepth,
            almostFullThreshold: almostFullThreshold,
            almostEmptyThreshold: almostEmptyThreshold,
            hasFlush: flush != null,
            payload: enqueueData,
          ),
        ) {
    if (outputBufferDepth < 0) {
      throw ArgumentError.value(
          outputBufferDepth, 'outputBufferDepth', 'Must not be negative.');
    }
    if (this.almostFullThreshold < 0 ||
        this.almostFullThreshold > capacity ||
        this.almostEmptyThreshold < 0 ||
        this.almostEmptyThreshold > capacity) {
      throw ArgumentError('Watermarks must be within the total capacity.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localFlush = flush == null ? Const(0) : addInput('flush', flush);
    final localEnqueue = addInput('enqueue', enqueue);
    final localData = addTypedInput('enqueueData', enqueueData);
    final localDequeue = addInput('dequeue', dequeue);
    addOutput('canEnqueue');
    addOutput('headValid');
    head = addTypedPayloadOutput(this, 'head', localData);
    final countWidth = max(1, (capacity + 1).log2Ceil);
    addOutput('occupancy', width: countWidth);
    addOutput('empty');
    addOutput('full');
    addOutput('almostFull');
    addOutput('almostEmpty');

    // The late-bound storage and the output stages are built on handshakes,
    // so each action is presented to them as one side of an internal one.
    final storageReset =
        (localReset | localFlush).named('${name}_storage_reset');
    final storageInput =
        ReadyAndValidInterface<LogicType>(localData.cloneTyped());
    final storageOutput =
        ReadyAndValidInterface<LogicType>(localData.cloneTyped());
    storageBinding.instantiate(
        clk: localClk,
        reset: localReset,
        flush: localFlush,
        upstream: storageInput,
        downstream: storageOutput,
        name: '${name}_storage');
    storageInput.valid <= localEnqueue & ~localFlush;
    storageInput.data <= localData;
    canEnqueue <= storageInput.ready & ~localFlush;

    final ReadyValidInterface<LogicType> offer;
    if (outputBufferDepth == 0) {
      offer = storageOutput;
    } else {
      offer = IrrevocableReadyValidInterface<LogicType>(localData.cloneTyped());
      ReadyValidElasticPipeline<LogicType>(
          clk: localClk,
          reset: storageReset,
          upstream: storageOutput,
          downstream: offer,
          depth: outputBufferDepth,
          name: '${name}_front_buffer');
    }
    headValid <= offer.valid;
    head <= offer.data;
    offer.ready <= localDequeue;

    final enqueueTaken =
        (localEnqueue & canEnqueue).named('${name}_enqueue_taken');
    final dequeueTaken =
        (localDequeue & headValid).named('${name}_dequeue_taken');
    final enqueueOnlyTaken =
        (enqueueTaken & ~dequeueTaken).named('${name}_enqueue_only_taken');
    final dequeueOnlyTaken =
        (~enqueueTaken & dequeueTaken).named('${name}_dequeue_only_taken');
    empty <= occupancy.eq(0);
    full <= occupancy.eq(capacity);
    almostFull <=
        occupancy.gte(Const(this.almostFullThreshold, width: countWidth));
    almostEmpty <=
        occupancy.lte(Const(this.almostEmptyThreshold, width: countWidth));
    Sequential(localClk, reset: storageReset, resetValues: {
      occupancy: 0
    }, [
      If(enqueueOnlyTaken, then: [occupancy < occupancy + 1]),
      If(dequeueOnlyTaken, then: [occupancy < occupancy - 1]),
    ]);
  }

  static String _definitionName(
    ReadyValidStorageQueueBinding<Logic> binding, {
    required int outputBufferDepth,
    required int? almostFullThreshold,
    required int? almostEmptyThreshold,
    required bool hasFlush,
    required Logic payload,
  }) {
    final capacity = binding.contract.capacity + outputBufferDepth;
    return 'StorageQueue_D${binding.request.depth}_'
        'L${binding.request.requestedOutputLatency}_'
        'B${outputBufferDepth}_S${binding.identity}_'
        'AF${almostFullThreshold ?? capacity}_AE${almostEmptyThreshold ?? 0}_'
        '${hasFlush ? 'Flush' : 'NoFlush'}_'
        '${payloadShapesIdentity([payload])}';
  }
}
