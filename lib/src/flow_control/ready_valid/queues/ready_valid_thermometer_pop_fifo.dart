// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_thermometer_pop_fifo.dart
// Scalar-ingress FIFO with a thermometer-coded multi-pop head window.
//
// 2026 October 30
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

CompactedLanes<LogicType> _thermometerPopLanes<LogicType extends Logic>(
  LogicType prototype, {
  required int laneCount,
  required int countWidth,
  required String name,
}) =>
    CompactedLanes(
      TypedLogicArray<LogicType, LogicValue>(
        [laneCount],
        ({name}) => prototype.cloneTyped(name: name),
        name: '${name}_lanes',
      ),
      countWidth: countWidth,
      name: name,
    );

Logic _advanceThermometerPointer(
  Logic pointer,
  Logic amount, {
  required int capacity,
  required int pointerWidth,
}) {
  final width = max(pointer.width, amount.width) + 1;
  final sum = pointer.zeroExtend(width) + amount.zeroExtend(width);
  final wrapped = mux(
    sum.gte(Const(capacity, width: width)),
    sum - Const(capacity, width: width),
    sum,
  );
  return wrapped.slice(pointerWidth - 1, 0).named('advanced_pointer');
}

/// A scalar-ingress FIFO with an N-entry direct head window.
///
/// [popMask] is a low-bit thermometer code: bit zero selects the oldest
/// visible entry, and every selected bit must be preceded by selected lower
/// bits. A nonzero non-prefix mask, or one that requests more entries than
/// [head] exposes, raises [invalidPopMask] and does not remove data.
///
/// The direct [head] window deliberately is not a ready/valid offer. It may
/// grow as scalar entries arrive until [laneCount] entries are visible. This
/// makes the component suitable for issue, decode, and other lane-granular
/// consumers that choose a thermometer-coded number of oldest entries to pop.
/// {@category Memory}
class ReadyValidThermometerPopFifo<LogicType extends Logic> extends Module
    implements ReadyValidStorageStatus {
  /// Maximum number of oldest entries that can be removed in one cycle.
  final int laneCount;

  @override
  final int capacity;

  /// Width of `head.validCount` and [acceptedPopCount].
  final int countWidth;

  /// Scalar ready/valid ingress.
  late final ReadyValidInterface<LogicType> upstream;

  /// Directly visible dense window of oldest retained entries.
  late final CompactedLanes<LogicType> head;

  /// High when [head] contains at least one valid entry.
  Logic get headValid => output('headValid');

  /// Low-bit thermometer request selecting oldest entries to remove.
  Logic get popMask => input('popMask');

  /// Prefix mask actually removed on the current accepted pop.
  Logic get acceptedPopMask => output('acceptedPopMask');

  /// Number of entries actually removed on the current accepted pop.
  Logic get acceptedPopCount => output('acceptedPopCount');

  /// High when [popMask] is nonzero but not a legal visible prefix.
  Logic get invalidPopMask => output('invalidPopMask');

  @override
  Logic get occupancy => output('occupancy');

  @override
  Logic get empty => output('empty');

  @override
  Logic get full => output('full');

  /// Creates a scalar-ingress thermometer-pop FIFO.
  ReadyValidThermometerPopFifo({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<LogicType> upstream,
    required Logic popMask,
    required this.laneCount,
    required this.capacity,
    Logic? flush,
    super.name = 'ready_valid_thermometer_pop_fifo',
  })  : countWidth = max(1, (laneCount + 1).log2Ceil),
        super(
          definitionName: 'ReadyValidThermometerPopFifo_'
              'L${laneCount}_C${capacity}_'
              '${flush == null ? 'NoFlush' : 'Flush'}_'
              '${upstream.data.name}_${payloadShapeIdentity(upstream.data)}',
        ) {
    if (laneCount < 1 || capacity < laneCount) {
      throw ArgumentError(
        'laneCount must be positive and capacity must be at least laneCount.',
      );
    }
    if (popMask.width != laneCount) {
      throw ArgumentError.value(
        popMask,
        'popMask',
        'Must contain one bit for every visible head lane.',
      );
    }
    upstream.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localFlush = flush == null ? Const(0) : addInput('flush', flush);
    final localPopMask = addInput('popMask', popMask, width: laneCount);
    this.upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );

    final occupancyWidth = max(1, (capacity + 1).log2Ceil);
    final pointerWidth = max(1, capacity.log2Ceil);
    final arithmeticWidth = [
          occupancyWidth,
          pointerWidth,
          countWidth,
        ].reduce(max) +
        1;
    final readPointer =
        Logic(name: '${name}_read_pointer', width: pointerWidth);
    final writePointer =
        Logic(name: '${name}_write_pointer', width: pointerWidth);
    final stored = [
      for (var slot = 0; slot < capacity; slot++)
        this.upstream.data.cloneTyped(name: '${name}_slot_$slot'),
    ];

    addOutput('occupancy', width: occupancyWidth);
    addOutput('empty');
    addOutput('full');
    addOutput('headValid');
    addOutput('acceptedPopMask', width: laneCount);
    addOutput('acceptedPopCount', width: countWidth);
    addOutput('invalidPopMask');
    head = addTypedPayloadOutput(
      this,
      'head',
      _thermometerPopLanes(
        this.upstream.data,
        laneCount: laneCount,
        countWidth: countWidth,
        name: '${name}_head',
      ),
    );

    final current = occupancy.zeroExtend(arithmeticWidth);
    final visibleWide = mux(
      current.lte(Const(laneCount, width: arithmeticWidth)),
      current,
      Const(laneCount, width: arithmeticWidth),
    );
    final visibleCount =
        visibleWide.slice(countWidth - 1, 0).named('${name}_visible_count');
    final rawPopCount = Count(localPopMask).count;
    final requestedPopCount =
        rawPopCount.zeroExtend(arithmeticWidth).named('${name}_pop_count');
    final incrementedMask =
        (localPopMask + Const(1, width: laneCount)).slice(laneCount - 1, 0);
    final isPrefixMask =
        (localPopMask & incrementedMask).eq(0).named('${name}_is_prefix_mask');
    final hasPopRequest = localPopMask.or().named('${name}_has_pop_request');
    final popAccepted = (hasPopRequest &
            isPrefixMask &
            requestedPopCount.lte(visibleWide) &
            ~localReset &
            ~localFlush)
        .named('${name}_pop_accepted');
    final acceptedCount = mux(
      popAccepted,
      requestedPopCount,
      Const(0, width: arithmeticWidth),
    ).named('${name}_accepted_pop_count');
    final canPush =
        (current.lt(Const(capacity, width: arithmeticWidth)) | popAccepted)
            .named('${name}_can_push');
    this.upstream.ready <= canPush & ~localReset & ~localFlush;
    final pushAccepted = this.upstream.accepted.named('${name}_push_accepted');
    final nextOccupancy =
        (current - acceptedCount + pushAccepted.zeroExtend(arithmeticWidth))
            .named('${name}_next_occupancy');

    head.validCount <= visibleCount;
    head.consumedMask <=
        [
          for (var lane = 0; lane < laneCount; lane++)
            Const(lane, width: arithmeticWidth).lt(visibleWide),
        ].reversed.toList(growable: false).concat();
    for (var lane = 0; lane < laneCount; lane++) {
      Logic selected = Const(0, width: this.upstream.data.width);
      for (var base = capacity - 1; base >= 0; base--) {
        selected = mux(
          readPointer.eq(base),
          stored[(base + lane) % capacity],
          selected,
        );
      }
      head.lanes.arrayElements[lane] <=
          mux(
            Const(lane, width: arithmeticWidth).lt(visibleWide),
            selected,
            Const(0, width: selected.width),
          );
    }

    empty <= occupancy.eq(0);
    full <= occupancy.eq(capacity);
    headValid <= occupancy.neq(0) & ~localReset & ~localFlush;
    acceptedPopCount <= acceptedCount.slice(countWidth - 1, 0);
    acceptedPopMask <=
        [
          for (var lane = 0; lane < laneCount; lane++)
            Const(lane, width: arithmeticWidth).lt(acceptedCount),
        ].reversed.toList(growable: false).concat();
    invalidPopMask <=
        hasPopRequest & (~isPrefixMask | requestedPopCount.gt(visibleWide));

    final storageReset =
        (localReset | localFlush).named('${name}_storage_reset');
    Sequential(localClk, reset: storageReset, resetValues: {
      occupancy: 0,
      readPointer: 0,
      writePointer: 0,
      for (final entry in stored) entry: 0,
    }, [
      occupancy < nextOccupancy.slice(occupancyWidth - 1, 0),
      readPointer <
          _advanceThermometerPointer(
            readPointer,
            acceptedCount,
            capacity: capacity,
            pointerWidth: pointerWidth,
          ),
      writePointer <
          _advanceThermometerPointer(
            writePointer,
            pushAccepted.zeroExtend(arithmeticWidth),
            capacity: capacity,
            pointerWidth: pointerWidth,
          ),
      If(pushAccepted, then: [
        for (var slot = 0; slot < capacity; slot++)
          If(writePointer.eq(slot), then: [
            stored[slot] < this.upstream.data,
          ]),
      ]),
    ]);
  }
}
