// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// counted_queue_core.dart
// Protocol-neutral register-backed queue of counted lane bundles.
//
// 2026 December 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A protocol-neutral, register-backed queue of dense counted lane bundles.
///
/// The parent owns both actions. Asserting `enqueue` while [canEnqueue] is
/// high atomically stores every leading lane of `enqueueData` identified by
/// its `validCount`; a bundle is never partly stored. Asserting `dequeue`
/// while [headValid] is high removes `dequeueCount` leading lanes of [head].
/// An action offered while its condition is low is ignored, so a parent may
/// drive `enqueue` and `dequeue` from a boundary's valid and ready signals.
///
/// [canEnqueue] accounts for the slots a same-cycle `dequeue` releases,
/// including complete replacement while full, so it depends combinationally
/// on `dequeue`, `dequeueCount`, and the offered `validCount`.
///
/// [head] is a stable ordered window of the oldest lanes, visible from
/// registered storage. The first cycle in which [headValid] is high without a
/// `dequeue` snapshots the visible count, so later enqueues cannot enlarge an
/// offer that the parent is retaining. Reset and the optional destructive
/// `flush` empty the queue and end any retained offer. There is no
/// empty-queue bypass.
///
/// A zero or oversized enqueue count is taken as a diagnostic action that
/// stores nothing and raises [invalidEnqueueCount]. A zero or oversized
/// dequeue count is clamped to one through the number of offered lanes and
/// raises [invalidDequeueCount].
///
/// Storage is a circular array that may have a non-power-of-two [capacity].
/// Supply [bankingTopology] to partition the slots into explicit
/// conflict-free 1R1W register banks.
///
/// `ReadyValidCountedQueue` attaches this core to ready/valid boundaries.
/// {@category Flow Control}
class CountedQueue<LogicType extends Logic> extends Module {
  /// Maximum number of lanes stored or offered by one action.
  final int laneCount;

  /// Number of lanes the queue can retain.
  final int capacity;

  /// Occupancy at or above this value asserts [almostFull].
  final int almostFullThreshold;

  /// Occupancy at or below this value asserts [almostEmpty].
  final int almostEmptyThreshold;

  /// Optional explicit conflict-free register-bank geometry.
  final CountedQueueBankingTopology? bankingTopology;

  /// High when the offered bundle would be stored by `enqueue`.
  Logic get canEnqueue => output('canEnqueue');

  /// High while [head] offers at least one lane.
  Logic get headValid => output('headValid');

  /// Dense window of the oldest lanes, with unused lanes zero.
  late final CompactedLanes<LogicType> head;

  /// Number of lanes currently retained.
  Logic get occupancy => output('occupancy');

  /// Number of currently unused storage slots.
  Logic get availableCount => output('availableCount');

  /// High when no lane is retained.
  Logic get empty => output('empty');

  /// High when every slot is occupied.
  Logic get full => output('full');

  /// High when occupancy reaches [almostFullThreshold].
  Logic get almostFull => output('almostFull');

  /// High when occupancy is at most [almostEmptyThreshold].
  Logic get almostEmpty => output('almostEmpty');

  /// Number of lanes stored in the current cycle.
  Logic get acceptedEnqueueCount => output('acceptedEnqueueCount');

  /// Number of lanes removed in the current cycle.
  Logic get acceptedDequeueCount => output('acceptedDequeueCount');

  /// High when a taken enqueue has a zero or oversized count.
  Logic get invalidEnqueueCount => output('invalidEnqueueCount');

  /// High when a taken dequeue requests zero or too many lanes.
  Logic get invalidDequeueCount => output('invalidDequeueCount');

  /// Creates a counted queue driven by `enqueue` and `dequeue` actions.
  CountedQueue({
    required Logic clk,
    required Logic reset,
    required Logic enqueue,
    required CompactedLanes<LogicType> enqueueData,
    required Logic dequeue,
    required Logic dequeueCount,
    required this.capacity,
    int? almostFullThreshold,
    int? almostEmptyThreshold,
    this.bankingTopology,
    Logic? flush,
    super.name = 'counted_queue',
  })  : laneCount = enqueueData.laneCount,
        almostFullThreshold = almostFullThreshold ?? capacity,
        almostEmptyThreshold = almostEmptyThreshold ?? 0,
        super(
          definitionName: 'CountedQueue_'
              'L${enqueueData.laneCount}_C${capacity}_'
              'AF${almostFullThreshold ?? capacity}_'
              'AE${almostEmptyThreshold ?? 0}_'
              '${bankingTopology?.identity ?? 'flat'}_'
              'W${enqueueData.lanes.elementWidth}_'
              'D${dequeueCount.width}_${flush == null ? 'NoFlush' : 'Flush'}_'
              '${payloadShapesIdentity([enqueueData])}',
        ) {
    if (capacity < 1) {
      throw ArgumentError.value(capacity, 'capacity', 'Must be positive.');
    }
    if (!rohdPayloadsCompatible(enqueueData.lanes.arrayElements,
        ignoreConstantNames: true)) {
      throw ArgumentError('Routed lane payloads must be compatible.');
    }
    if (dequeueCount.width < enqueueData.countWidth) {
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

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localFlush = flush == null ? Const(0) : addInput('flush', flush);
    final localEnqueue = addInput('enqueue', enqueue);
    final localData = addTypedInput('enqueueData', enqueueData);
    final localDequeue = addInput('dequeue', dequeue);
    final localDequeueCount =
        addInput('dequeueCount', dequeueCount, width: dequeueCount.width);
    addOutput('canEnqueue');
    addOutput('headValid');
    head = addTypedPayloadOutput(this, 'head', localData);

    final occupancyWidth = max(1, (capacity + 1).log2Ceil);
    final pointerWidth = max(1, capacity.log2Ceil);
    final arithmeticWidth = [
          occupancyWidth,
          pointerWidth,
          localData.validCount.width,
          localDequeueCount.width,
        ].reduce(max) +
        1;
    addOutput('occupancy', width: occupancyWidth);
    addOutput('availableCount', width: occupancyWidth);
    addOutput('empty');
    addOutput('full');
    addOutput('almostFull');
    addOutput('almostEmpty');
    addOutput('acceptedEnqueueCount', width: localData.validCount.width);
    addOutput('acceptedDequeueCount', width: head.validCount.width);
    addOutput('invalidEnqueueCount');
    addOutput('invalidDequeueCount');

    final readPointer =
        Logic(name: '${name}_read_pointer', width: pointerWidth);
    final writePointer =
        Logic(name: '${name}_write_pointer', width: pointerWidth);
    final offerLocked = Logic(name: '${name}_offer_locked');
    final lockedOfferCount = Logic(
      name: '${name}_locked_offer_count',
      width: head.validCount.width,
    );
    final slots = [
      for (var slot = 0; slot < capacity; slot++)
        localData.lanes.arrayElements.first
            .cloneTyped(name: _slotName(name, slot, bankingTopology)),
    ];
    final current = occupancy.zeroExtend(arithmeticWidth);
    final inputCount = localData.validCount.zeroExtend(arithmeticWidth);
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
      head.validCount.width,
    );
    final outputCount = mux(offerLocked, lockedOfferCount, currentOutputCount);
    final outputCountWide = outputCount.zeroExtend(arithmeticWidth);

    headValid <= occupancy.neq(0) & ~localFlush & ~localReset;
    head.validCount <= outputCount;
    head.consumedMask <=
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
      head.lanes.arrayElements[lane] <=
          mux(
            Const(lane, width: arithmeticWidth).lt(outputCountWide),
            visibleLaneData[lane],
            Const(0, width: visibleLaneData[lane].width),
          );
    }

    final outputAccepted =
        (localDequeue & headValid).named('${name}_dequeue_taken');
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
    canEnqueue <=
        ~localFlush &
            ~localReset &
            mux(
              inputCountValid,
              inputCount.lte(availableAfterDequeue),
              Const(1),
            );
    final inputAccepted =
        (localEnqueue & canEnqueue).named('${name}_enqueue_taken');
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
            topology.layout.bankEntryCount(bank),
        ].reduce(max).log2Ceil,
      );
      for (var bank = 0; bank < topology.bankCount; bank++) {
        Logic enable = Const(0);
        Logic row = Const(0, width: rowWidth);
        Logic data = localData.lanes.arrayElements.first;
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
              localData.lanes.arrayElements[lane],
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
      If(~offerLocked & headValid & ~outputAccepted, then: [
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
                slots[slot] < localData.lanes.arrayElements[lane],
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
