// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_fifo_id_tracker.dart
// FIFO-backed duplicate-aware dense request-ID presence tracking.
//
// 2026 October 30
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Tracks which dense request IDs are retained by a thermometer-pop FIFO.
///
/// Every scalar accepted [upstream] item increments its tag's reference count.
/// Every lane selected by [popMask] decrements the corresponding retained
/// item's count. [idPresent] therefore remains asserted while any duplicate
/// request with that ID is stored. The count update folds a scalar enqueue and
/// all accepted pops on the same clock edge.
///
/// [idCount] must equal the full tag space represented by
/// `upstream.data.tagWidth`, keeping [idPresent] a direct per-ID bitmap rather
/// than an associative query interface.
/// {@category Memory}
class ReadyValidFifoIdTracker<LogicType extends Logic> extends Module
    implements ReadyValidStorageStatus {
  /// Number of direct request-ID counters.
  final int idCount;

  /// Maximum number of entries removed on one cycle.
  final int laneCount;

  @override
  final int capacity;

  /// Width of each retained per-ID reference count.
  final int referenceCountWidth;

  /// Tagged scalar ingress.
  late final ReadyValidInterface<Tagged<LogicType>> upstream;

  /// Directly visible dense window of oldest retained tagged entries.
  late final CompactedLanes<Tagged<LogicType>> head;

  /// High when [head] contains at least one valid entry.
  Logic get headValid => output('headValid');

  /// Low-bit thermometer request selecting oldest head entries to remove.
  Logic get popMask => input('popMask');

  /// Prefix mask actually removed on the current accepted pop.
  Logic get acceptedPopMask => output('acceptedPopMask');

  /// Number of entries removed on the current accepted pop.
  Logic get acceptedPopCount => output('acceptedPopCount');

  /// High when [popMask] is nonzero but not a legal visible prefix.
  Logic get invalidPopMask => output('invalidPopMask');

  /// One bit per ID, high whenever at least one retained entry has that ID.
  Logic get idPresent => output('idPresent');

  @override
  Logic get occupancy => output('occupancy');

  @override
  Logic get empty => output('empty');

  @override
  Logic get full => output('full');

  /// Creates a FIFO-backed dense ID presence tracker.
  ReadyValidFifoIdTracker({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Tagged<LogicType>> upstream,
    required Logic popMask,
    required this.idCount,
    required this.laneCount,
    required this.capacity,
    Logic? flush,
    super.name = 'ready_valid_fifo_id_tracker',
  })  : referenceCountWidth = max(1, (capacity + 1).log2Ceil),
        super(
          definitionName: 'ReadyValidFifoIdTracker_'
              'I${idCount}_L${laneCount}_C${capacity}_'
              '${flush == null ? 'NoFlush' : 'Flush'}_'
              '${upstream.data.data.name}_'
              '${payloadShapeIdentity(upstream.data)}',
        ) {
    if (idCount < 2 ||
        idCount != (1 << upstream.data.tagWidth) ||
        popMask.width != laneCount ||
        capacity < laneCount) {
      throw ArgumentError(
        'idCount must match the complete tag space, popMask must match '
        'laneCount, and capacity must be at least laneCount.',
      );
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localPopMask = addInput('popMask', popMask, width: laneCount);
    final localFlush = flush == null ? Const(0) : addInput('flush', flush);
    this.upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );

    final fifo = ReadyValidThermometerPopFifo<Tagged<LogicType>>(
      clk: localClk,
      reset: localReset,
      flush: localFlush,
      upstream: this.upstream,
      popMask: localPopMask,
      laneCount: laneCount,
      capacity: capacity,
      name: '${name}_fifo',
    );
    head = addTypedPayloadOutput(this, 'head', fifo.head);
    head <= fifo.head;
    addOutput('headValid') <= fifo.headValid;
    addOutput('acceptedPopMask', width: laneCount) <= fifo.acceptedPopMask;
    addOutput('acceptedPopCount', width: fifo.acceptedPopCount.width) <=
        fifo.acceptedPopCount;
    addOutput('invalidPopMask') <= fifo.invalidPopMask;
    addOutput('occupancy', width: fifo.occupancy.width) <= fifo.occupancy;
    addOutput('empty') <= fifo.empty;
    addOutput('full') <= fifo.full;
    addOutput('idPresent', width: idCount);

    final referenceCounts = [
      for (var id = 0; id < idCount; id++)
        Logic(
          name: '${name}_reference_count_$id',
          width: referenceCountWidth,
        ),
    ];
    idPresent <=
        [
          for (final count in referenceCounts) count.neq(0),
        ].reversed.toList(growable: false).concat();

    final arithmeticWidth = max(
          referenceCountWidth,
          max(1, (laneCount + 1).log2Ceil),
        ) +
        1;
    final pushAccepted = this.upstream.accepted.named('${name}_push_accepted');
    final storageReset =
        (localReset | localFlush).named('${name}_storage_reset');
    Sequential(localClk, reset: storageReset, resetValues: {
      for (final count in referenceCounts) count: 0,
    }, [
      for (var id = 0; id < idCount; id++)
        () {
          final pushForId = (pushAccepted &
                  this
                      .upstream
                      .data
                      .tag
                      .eq(Const(id, width: this.upstream.data.tagWidth)))
              .zeroExtend(arithmeticWidth);
          Logic popForId = Const(0, width: arithmeticWidth);
          for (var lane = 0; lane < laneCount; lane++) {
            popForId = (popForId +
                    (fifo.acceptedPopMask[lane] &
                            fifo.head.lanes.arrayElements[lane].tag.eq(
                              Const(
                                id,
                                width: this.upstream.data.tagWidth,
                              ),
                            ))
                        .zeroExtend(arithmeticWidth))
                .named('${name}_id_${id}_pop_count_$lane');
          }
          final nextCount = (referenceCounts[id].zeroExtend(arithmeticWidth) +
                  pushForId -
                  popForId)
              .named('${name}_id_${id}_next_count');
          return referenceCounts[id] <
              nextCount.slice(referenceCountWidth - 1, 0);
        }(),
    ]);
  }
}
