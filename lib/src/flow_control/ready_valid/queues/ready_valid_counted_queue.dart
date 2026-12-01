// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_counted_queue.dart
// Ordered variable-width enqueue and dequeue storage.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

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
abstract interface class CountedWideQueue<LogicType extends Logic>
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
typedef CountedWideQueueBuilder<LogicType extends Logic>
    = CountedWideQueue<LogicType> Function({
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
class CountedWideQueueFunctor<LogicType extends Logic> {
  // The public call boundary retains the payload type and its runtime check.
  // ignore: unsafe_variance
  final CountedWideQueueBuilder<LogicType> _build;

  /// Stable SystemVerilog-safe implementation identity.
  final String identity;

  /// Creates a named counted wide-queue implementation functor.
  const CountedWideQueueFunctor(this.identity, this._build);

  /// Instantiates the selected counted wide-queue implementation.
  CountedWideQueue<LogicType> call({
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
/// bind through [CountedWideQueueFunctor] without changing queue semantics.
/// {@category Memory}
class ReadyValidCountedQueue<LogicType extends Logic> extends Module
    implements CountedWideQueue<LogicType> {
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
              'D${dequeueCount.width}_${flush == null ? 'NoFlush' : 'Flush'}_'
              '${payloadShapesIdentity([upstream.data, downstream.data])}',
        ) {
    if (capacity < 1) {
      throw ArgumentError.value(capacity, 'capacity', 'Must be positive.');
    }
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
    if (dequeueCount.width < upstream.data.countWidth) {
      throw ArgumentError(
          'dequeueCount must represent every offered lane count.');
    }
    if (this.almostFullThreshold < 0 ||
        this.almostFullThreshold > capacity ||
        this.almostEmptyThreshold < 0 ||
        this.almostEmptyThreshold > capacity) {
      throw ArgumentError(
          'Queue thresholds must be between zero and capacity inclusive.');
    }
    if (bankingTopology != null) {
      if (bankingTopology!.capacity != capacity ||
          bankingTopology!.laneCount != laneCount) {
        throw ArgumentError(
            'Banking topology capacity and lane count must match the queue.');
      }
      bankingTopology!.requireCompatible();
    }
    upstream.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    downstream.requireConsumerComposableWith(ReadyValidContract.irrevocable,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localFlush = flush == null ? Const(0) : addInput('flush', flush);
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

    final occupancyWidth = max(1, (capacity + 1).log2Ceil);
    final pointerWidth = max(1, capacity.log2Ceil);
    final arithmeticWidth = [
          occupancyWidth,
          pointerWidth,
          this.upstream.data.validCount.width,
          localDequeueCount.width,
        ].reduce(max) +
        1;
    addOutput('occupancy', width: occupancyWidth);
    addOutput('availableCount', width: occupancyWidth);
    addOutput('empty');
    addOutput('full');
    addOutput('almostFull');
    addOutput('almostEmpty');
    addOutput('acceptedEnqueueCount',
        width: this.upstream.data.validCount.width);
    addOutput('acceptedDequeueCount',
        width: this.downstream.data.validCount.width);
    addOutput('invalidEnqueueCount');
    addOutput('invalidDequeueCount');

    final readPointer =
        Logic(name: '${name}_read_pointer', width: pointerWidth);
    final writePointer =
        Logic(name: '${name}_write_pointer', width: pointerWidth);
    final offerLocked = Logic(name: '${name}_offer_locked');
    final lockedOfferCount = Logic(
      name: '${name}_locked_offer_count',
      width: this.downstream.data.validCount.width,
    );
    final slots = [
      for (var slot = 0; slot < capacity; slot++)
        this
            .upstream
            .data
            .lanes
            .arrayElements
            .first
            .cloneTyped(name: _slotName(name, slot, bankingTopology)),
    ];
    final current = occupancy.zeroExtend(arithmeticWidth);
    final inputCount =
        this.upstream.data.validCount.zeroExtend(arithmeticWidth);
    final requestedDequeue = localDequeueCount.zeroExtend(arithmeticWidth);
    final maximumBundle = min(laneCount, capacity);
    final inputCountValid = inputCount.neq(0) &
        inputCount.lte(Const(maximumBundle, width: arithmeticWidth));
    final offeredWide = mux(
      current.lte(Const(laneCount, width: arithmeticWidth)),
      current,
      Const(laneCount, width: arithmeticWidth),
    );
    final currentOutputCount = offeredWide.getRange(
      0,
      this.downstream.data.validCount.width,
    );
    final outputCount = mux(offerLocked, lockedOfferCount, currentOutputCount);
    final outputCountWide = outputCount.zeroExtend(arithmeticWidth);

    this.downstream.valid <= occupancy.neq(0) & ~localFlush & ~localReset;
    this.downstream.data.validCount <= outputCount;
    this.downstream.data.consumedMask <=
        [
          for (var lane = 0; lane < laneCount; lane++)
            Const(lane, width: arithmeticWidth).lt(outputCountWide),
        ].reversed.toList(growable: false).concat();
    final visibleLaneData = bankingTopology == null
        ? [
            for (var lane = 0; lane < laneCount; lane++)
              _flatReadLane(
                slots: slots,
                readPointer: readPointer,
                lane: lane,
                capacity: capacity,
              ),
          ]
        : _bankedReadLanes(
            slots: slots,
            readPointer: readPointer,
            laneCount: laneCount,
            topology: bankingTopology!,
          );
    for (var lane = 0; lane < laneCount; lane++) {
      this.downstream.data.lanes.arrayElements[lane] <=
          mux(
            Const(lane, width: arithmeticWidth).lt(outputCountWide),
            visibleLaneData[lane],
            Const(0, width: visibleLaneData[lane].width),
          );
    }

    final outputAccepted = this.downstream.accepted;
    final dequeueCountValid =
        requestedDequeue.neq(0) & requestedDequeue.lte(outputCountWide);
    final clampedDequeue = mux(
      requestedDequeue.eq(0),
      Const(1, width: arithmeticWidth),
      mux(
        requestedDequeue.lte(outputCountWide),
        requestedDequeue,
        outputCountWide,
      ),
    );
    final consumedCount = mux(
      outputAccepted,
      clampedDequeue,
      Const(0, width: arithmeticWidth),
    );
    final availableAfterDequeue =
        Const(capacity, width: arithmeticWidth) - current + consumedCount;
    this.upstream.ready <=
        ~localFlush &
            ~localReset &
            mux(
              inputCountValid,
              inputCount.lte(availableAfterDequeue),
              Const(1),
            );
    final inputAccepted = this.upstream.accepted;
    final enqueuedCount = mux(
      inputAccepted & inputCountValid,
      inputCount,
      Const(0, width: arithmeticWidth),
    );
    final nextOccupancy = current - consumedCount + enqueuedCount;

    acceptedEnqueueCount <=
        enqueuedCount.getRange(
          0,
          acceptedEnqueueCount.width,
        );
    acceptedDequeueCount <=
        consumedCount.getRange(
          0,
          acceptedDequeueCount.width,
        );
    invalidEnqueueCount <= inputAccepted & ~inputCountValid;
    invalidDequeueCount <= outputAccepted & ~dequeueCountValid;
    availableCount <= Const(capacity, width: occupancyWidth) - occupancy;
    empty <= occupancy.eq(0);
    full <= occupancy.eq(capacity);
    almostFull <=
        ~occupancy.lt(Const(this.almostFullThreshold, width: occupancyWidth));
    almostEmpty <=
        occupancy.lte(Const(this.almostEmptyThreshold, width: occupancyWidth));

    final storageReset =
        (localReset | localFlush).named('${name}_storage_reset');
    final bankWriteEnables = <Logic>[];
    final bankWriteRows = <Logic>[];
    final bankWriteData = <Logic>[];
    if (bankingTopology != null) {
      final topology = bankingTopology!;
      final rowWidth = max(
        1,
        [
          for (var bank = 0; bank < topology.bankCount; bank++)
            topology.layout.bankDepth(bank),
        ].reduce(max).log2Ceil,
      );
      for (var bank = 0; bank < topology.bankCount; bank++) {
        Logic enable = Const(0);
        Logic row = Const(0, width: rowWidth);
        Logic data = this.upstream.data.lanes.arrayElements.first;
        for (var base = 0; base < capacity; base++) {
          for (var lane = 0; lane < topology.maximumTransferCount; lane++) {
            final slot = (base + lane) % capacity;
            final coordinate = topology.layout.coordinateOf(slot);
            if (coordinate.bank != bank) {
              continue;
            }
            final selected = inputAccepted &
                inputCountValid &
                Const(lane, width: arithmeticWidth).lt(inputCount) &
                writePointer.eq(base);
            enable = enable | selected;
            row = mux(
              selected,
              Const(coordinate.row, width: rowWidth),
              row,
            );
            data = mux(
              selected,
              this.upstream.data.lanes.arrayElements[lane],
              data,
            );
          }
        }
        bankWriteEnables.add(enable);
        bankWriteRows.add(row);
        bankWriteData.add(data);
      }
    }
    Sequential(localClk, reset: storageReset, resetValues: {
      occupancy: 0,
      readPointer: 0,
      writePointer: 0,
      offerLocked: 0,
      lockedOfferCount: 0,
      for (final slot in slots) slot: 0,
    }, [
      occupancy < nextOccupancy.getRange(0, occupancyWidth),
      If(~offerLocked & this.downstream.stalled, then: [
        offerLocked < 1,
        lockedOfferCount < currentOutputCount,
      ]),
      If(outputAccepted, then: [
        offerLocked < 0,
      ]),
      readPointer <
          _advancePointer(
            readPointer,
            consumedCount,
            capacity,
            pointerWidth,
          ),
      writePointer <
          _advancePointer(
            writePointer,
            enqueuedCount,
            capacity,
            pointerWidth,
          ),
      if (bankingTopology == null)
        for (var lane = 0; lane < laneCount; lane++)
          for (var slot = 0; slot < capacity; slot++)
            If(
              inputAccepted &
                  inputCountValid &
                  Const(lane, width: arithmeticWidth).lt(inputCount) &
                  _laneTargetsSlot(
                    pointer: writePointer,
                    lane: lane,
                    slot: slot,
                    capacity: capacity,
                  ),
              then: [
                slots[slot] < this.upstream.data.lanes.arrayElements[lane],
              ],
            )
      else
        for (var bank = 0; bank < bankingTopology!.bankCount; bank++)
          for (final slot in bankingTopology!.layout.indicesInBank(bank))
            If(
              bankWriteEnables[bank] &
                  bankWriteRows[bank]
                      .eq(bankingTopology!.layout.coordinateOf(slot).row),
              then: [
                slots[slot] < bankWriteData[bank],
              ],
            ),
    ]);
  }

  static String _slotName(
    String moduleName,
    int slot,
    CountedQueueBankingTopology? topology,
  ) {
    if (topology == null) {
      return '${moduleName}_slot_$slot';
    }
    final coordinate = topology.layout.coordinateOf(slot);
    return '${moduleName}_bank_${coordinate.bank}_row_${coordinate.row}';
  }

  static Logic _flatReadLane({
    required List<Logic> slots,
    required Logic readPointer,
    required int lane,
    required int capacity,
  }) {
    var selected = slots.first;
    for (var base = capacity - 1; base >= 0; base--) {
      selected = mux(
        readPointer.eq(base),
        slots[(base + lane) % capacity],
        selected,
      );
    }
    return selected;
  }

  static List<Logic> _bankedReadLanes({
    required List<Logic> slots,
    required Logic readPointer,
    required int laneCount,
    required CountedQueueBankingTopology topology,
  }) {
    final bankReadData = <Logic>[];
    for (var bank = 0; bank < topology.bankCount; bank++) {
      var selected = slots[topology.layout.indicesInBank(bank).first];
      for (var base = topology.capacity - 1; base >= 0; base--) {
        for (var lane = 0; lane < topology.maximumTransferCount; lane++) {
          final slot = (base + lane) % topology.capacity;
          if (topology.layout.coordinateOf(slot).bank == bank) {
            selected = mux(readPointer.eq(base), slots[slot], selected);
          }
        }
      }
      bankReadData.add(selected);
    }

    return [
      for (var lane = 0; lane < laneCount; lane++)
        () {
          var selected = bankReadData.first;
          for (var base = topology.capacity - 1; base >= 0; base--) {
            final slot = (base + lane) % topology.capacity;
            final bank = topology.layout.coordinateOf(slot).bank;
            selected = mux(readPointer.eq(base), bankReadData[bank], selected);
          }
          return selected;
        }(),
    ];
  }

  static Logic _advancePointer(
    Logic pointer,
    Logic count,
    int capacity,
    int pointerWidth,
  ) {
    final width = max(pointer.width, count.width) + 1;
    final sum = pointer.zeroExtend(width) + count.zeroExtend(width);
    final wrapped = mux(
      sum.gte(Const(capacity, width: width)),
      sum - Const(capacity, width: width),
      sum,
    );
    return wrapped.getRange(0, pointerWidth);
  }

  static Logic _laneTargetsSlot({
    required Logic pointer,
    required int lane,
    required int slot,
    required int capacity,
  }) =>
      [
        for (var base = 0; base < capacity; base++)
          pointer.eq(base) & Const((base + lane) % capacity == slot),
      ].rconcat().or();
}

/// Creates the portable register-backed counted wide-queue functor.
CountedWideQueueFunctor<LogicType>
    readyValidCountedQueueFunctor<LogicType extends Logic>() =>
        CountedWideQueueFunctor(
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
CountedWideQueueFunctor<LogicType>
    readyValidBankedCountedQueueFunctor<LogicType extends Logic>(
            CountedQueueBankingTopology topology) =>
        CountedWideQueueFunctor(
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
