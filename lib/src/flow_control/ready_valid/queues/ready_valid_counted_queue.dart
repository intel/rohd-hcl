// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_counted_queue.dart
// Ordered variable-width enqueue and dequeue storage.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Contract for an ordered queue that accepts and removes dense lane prefixes.
///
/// One accepted [upstream] transaction atomically enqueues every leading lane
/// identified by `validCount`; it never accepts only part of an input bundle.
/// [downstream] exposes a stable ordered head window. On an accepted output,
/// `dequeueCount` requests how many leading lanes to remove and
/// [acceptedDequeueCount] reports the actual removal.
///
/// The counted fields describe payload lanes within one ready/valid
/// transaction. They are distinct from credit accounting, which represents
/// capacity tokens across transactions.
///
/// Invalid zero or oversized counts are accepted as diagnostic transactions.
/// An invalid enqueue stores nothing. An invalid dequeue count is clamped to
/// one through the number of currently offered lanes, matching
/// `ReadyValidCountedLaneWindow`.
/// {@category Memory}
abstract interface class ReadyValidCountedWideQueue<LogicType extends Logic>
    implements ReadyValidStorageStatus {
  /// Maximum number of lanes accepted or exposed per transaction.
  int get laneCount;

  /// Dense, counted atomic enqueue bundle.
  ReadyValidInterface<CompactedLanes<LogicType>> get upstream;

  /// Stable dense head window.
  ReadyValidInterface<CompactedLanes<LogicType>> get downstream;

  /// Number of leading output lanes requested for removal.
  Logic get dequeueCount;

  /// Number of lanes accepted from the input in the current cycle.
  Logic get acceptedEnqueueCount;

  /// Number of lanes removed from the output in the current cycle.
  Logic get acceptedDequeueCount;

  /// Number of currently unused storage slots.
  Logic get availableCount;

  /// High when an accepted enqueue has a zero or oversized count.
  Logic get invalidEnqueueCount;

  /// High when an accepted dequeue requests zero or too many lanes.
  Logic get invalidDequeueCount;
}

/// Builds one counted wide-queue implementation.
typedef ReadyValidCountedWideQueueBuilder<LogicType extends Logic>
    = ReadyValidCountedWideQueue<LogicType> Function({
  required Logic clk,
  required Logic reset,
  required Logic flush,
  required ReadyValidInterface<CompactedLanes<LogicType>> upstream,
  required ReadyValidInterface<CompactedLanes<LogicType>> downstream,
  required Logic dequeueCount,
  required int capacity,
  required int almostFullThreshold,
  required int almostEmptyThreshold,
  required String name,
});

/// Late-bound implementation of a counted wide queue.
class ReadyValidCountedWideQueueFunctor<LogicType extends Logic> {
  // The public call boundary retains the payload type and its runtime check.
  // ignore: unsafe_variance
  final ReadyValidCountedWideQueueBuilder<LogicType> _build;

  /// Stable SystemVerilog-safe implementation identity.
  final String identity;

  /// Creates a named counted wide-queue implementation functor.
  const ReadyValidCountedWideQueueFunctor(this.identity, this._build);

  /// Instantiates the selected counted wide-queue implementation.
  ReadyValidCountedWideQueue<LogicType> call({
    required Logic clk,
    required Logic reset,
    required Logic flush,
    required ReadyValidInterface<CompactedLanes<LogicType>> upstream,
    required ReadyValidInterface<CompactedLanes<LogicType>> downstream,
    required Logic dequeueCount,
    required int capacity,
    required int almostFullThreshold,
    required int almostEmptyThreshold,
    required String name,
  }) =>
      _build(
        clk: clk,
        reset: reset,
        flush: flush,
        upstream: upstream,
        downstream: downstream,
        dequeueCount: dequeueCount,
        capacity: capacity,
        almostFullThreshold: almostFullThreshold,
        almostEmptyThreshold: almostEmptyThreshold,
        name: name,
      );
}

/// A portable register-backed counted wide queue.
///
/// Storage is a circular array with independent multi-lane read and write
/// wiring. Capacity may be non-power-of-two. A same-cycle dequeue immediately
/// contributes its released slots to atomic input admission, including complete
/// replacement while full.
///
/// The output is registered-storage visible and irrevocable while stalled.
/// The first stalled cycle snapshots the visible count so later tail enqueues
/// cannot enlarge the retained offer. The payload remains in its occupied ring
/// slots, which cannot be overwritten before that offer is accepted. Reset and
/// destructive flush terminate any outstanding offer. There is no empty-queue
/// bypass. [occupancy], [availableCount], and watermark outputs describe state
/// after all operations accepted on the preceding edge.
///
/// The output `consumedMask` identifies the valid leading lanes in the current
/// dense head window. It is therefore a prefix mask rather than a sparse source
/// mask produced by compaction.
///
/// This implementation makes every lane port explicit. Large or high-speed
/// instances can supply [bankingTopology] to partition slots into explicit
/// conflict-free 1R1W register banks. A future macro-backed implementation can
/// bind through [ReadyValidCountedWideQueueFunctor] without changing queue
/// semantics.
/// {@category Memory}
class ReadyValidCountedQueue<LogicType extends Logic> extends Module
    implements ReadyValidCountedWideQueue<LogicType> {
  @override
  final int laneCount;

  @override
  final int capacity;

  /// Occupancy at or above this value asserts [almostFull].
  final int almostFullThreshold;

  /// Occupancy at or below this value asserts [almostEmpty].
  final int almostEmptyThreshold;

  /// Optional explicit conflict-free register-bank geometry.
  final CountedQueueBankingTopology? bankingTopology;

  @override
  late final ReadyValidInterface<CompactedLanes<LogicType>> upstream;

  @override
  late final IrrevocableReadyValidInterface<CompactedLanes<LogicType>>
      downstream;

  @override
  Logic get dequeueCount => input('dequeueCount');

  @override
  Logic get occupancy => output('occupancy');

  @override
  Logic get availableCount => output('availableCount');

  @override
  Logic get empty => output('empty');

  @override
  Logic get full => output('full');

  /// High when occupancy reaches [almostFullThreshold].
  Logic get almostFull => output('almostFull');

  /// High when occupancy is at most [almostEmptyThreshold].
  Logic get almostEmpty => output('almostEmpty');

  @override
  Logic get acceptedEnqueueCount => output('acceptedEnqueueCount');

  @override
  Logic get acceptedDequeueCount => output('acceptedDequeueCount');

  @override
  Logic get invalidEnqueueCount => output('invalidEnqueueCount');

  @override
  Logic get invalidDequeueCount => output('invalidDequeueCount');

  /// Creates a portable counted wide queue.
  ReadyValidCountedQueue({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<CompactedLanes<LogicType>> upstream,
    required ReadyValidInterface<CompactedLanes<LogicType>> downstream,
    required Logic dequeueCount,
    required this.capacity,
    int? almostFullThreshold,
    int? almostEmptyThreshold,
    this.bankingTopology,
    Logic? flush,
    super.name = 'ready_valid_counted_queue',
  })  : laneCount = upstream.data.laneCount,
        almostFullThreshold = almostFullThreshold ?? capacity,
        almostEmptyThreshold = almostEmptyThreshold ?? 0,
        super(
          definitionName: 'ReadyValidCountedQueue_'
              'L${upstream.data.laneCount}_C${capacity}_'
              'AF${almostFullThreshold ?? capacity}_'
              'AE${almostEmptyThreshold ?? 0}_'
              '${bankingTopology?.identity ?? 'flat'}_'
              'W${upstream.data.lanes.elementWidth}_'
              'Count${upstream.data.countWidth}_'
              'D${dequeueCount.width}_${flush == null ? 'NoFlush' : 'Flush'}',
        ) {
    if (downstream.data.laneCount != laneCount ||
        downstream.data.lanes.elementWidth !=
            upstream.data.lanes.elementWidth ||
        downstream.data.countWidth != upstream.data.countWidth) {
      throw ArgumentError('Input and output counted-lane shapes must match.');
    }
    final inputs = upstream.data.lanes.arrayElements;
    if (!rohdPayloadsCompatible(inputs, ignoreConstantNames: true) ||
        inputs.any((input) => downstream.data.lanes.arrayElements.any(
            (output) => !rohdPayloadsCompatible([input, output],
                ignoreConstantNames: true)))) {
      throw ArgumentError('Routed lane payloads must be compatible.');
    }
    upstream.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    downstream.requireConsumerComposableWith(ReadyValidContract.irrevocable,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localFlush = flush == null ? null : addInput('flush', flush);
    this.upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<CompactedLanes<LogicType>>(
        downstream.data.cloneTyped(),
      ),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    final localDequeueCount =
        addInput('dequeueCount', dequeueCount, width: dequeueCount.width);

    final enqueue = Logic(name: 'enqueue');
    final dequeue = Logic(name: 'dequeue');
    final payload = this.upstream.data.cloneTyped(name: 'enqueue_data');
    final core = CountedQueue<LogicType>(
      clk: localClk,
      reset: localReset,
      enqueue: enqueue,
      enqueueData: payload,
      dequeue: dequeue,
      dequeueCount: localDequeueCount,
      capacity: capacity,
      almostFullThreshold: this.almostFullThreshold,
      almostEmptyThreshold: this.almostEmptyThreshold,
      bankingTopology: bankingTopology,
      flush: localFlush,
      name: 'core',
    );
    ReadyValidIngressAttachmentPolicy<CompactedLanes<LogicType>>(
      supportsSameCycleReplacement: true,
      storageDepth: capacity,
    ).attach(
      upstream: this.upstream,
      canAccept: core.canEnqueue,
      accept: enqueue,
      payload: payload,
    );
    // The boundary may be a packed bridge of the stored lane schema, so the
    // head is carried to it field by field.
    final head = this.downstream.data.cloneTyped(name: 'head');
    for (var lane = 0; lane < laneCount; lane++) {
      head.lanes.arrayElements[lane] <= core.head.lanes.arrayElements[lane];
    }
    head.validCount <= core.head.validCount;
    head.consumedMask <= core.head.consumedMask;
    ReadyValidEgressAttachmentPolicy<CompactedLanes<LogicType>>().attach(
      downstream: this.downstream,
      offerValid: core.headValid,
      payload: head,
      transfer: dequeue,
    );

    for (final status in [
      core.occupancy,
      core.availableCount,
      core.empty,
      core.full,
      core.almostFull,
      core.almostEmpty,
      core.acceptedEnqueueCount,
      core.acceptedDequeueCount,
      core.invalidEnqueueCount,
      core.invalidDequeueCount,
    ]) {
      addOutput(status.name, width: status.width) <= status;
    }
  }
}

/// Creates the portable register-backed counted wide-queue functor.
ReadyValidCountedWideQueueFunctor<LogicType>
    readyValidCountedQueueFunctor<LogicType extends Logic>() =>
        ReadyValidCountedWideQueueFunctor(
          'registerRing',
          ({
            required clk,
            required reset,
            required flush,
            required upstream,
            required downstream,
            required dequeueCount,
            required capacity,
            required almostFullThreshold,
            required almostEmptyThreshold,
            required name,
          }) =>
              ReadyValidCountedQueue<LogicType>(
            clk: clk,
            reset: reset,
            flush: flush,
            upstream: upstream,
            downstream: downstream,
            dequeueCount: dequeueCount,
            capacity: capacity,
            almostFullThreshold: almostFullThreshold,
            almostEmptyThreshold: almostEmptyThreshold,
            name: name,
          ),
        );

/// Creates counted queues backed by the conflict-free register banks in
/// [topology].
///
/// The topology must match each requested queue's capacity and lane count.
/// Incompatible circular windows are rejected rather than serialized.
ReadyValidCountedWideQueueFunctor<LogicType>
    readyValidBankedCountedQueueFunctor<LogicType extends Logic>(
            CountedQueueBankingTopology topology) =>
        ReadyValidCountedWideQueueFunctor(
          'registerBanks_${topology.identity}',
          ({
            required clk,
            required reset,
            required flush,
            required upstream,
            required downstream,
            required dequeueCount,
            required capacity,
            required almostFullThreshold,
            required almostEmptyThreshold,
            required name,
          }) =>
              ReadyValidCountedQueue<LogicType>(
            clk: clk,
            reset: reset,
            flush: flush,
            upstream: upstream,
            downstream: downstream,
            dequeueCount: dequeueCount,
            capacity: capacity,
            almostFullThreshold: almostFullThreshold,
            almostEmptyThreshold: almostEmptyThreshold,
            bankingTopology: topology,
            name: name,
          ),
        );
