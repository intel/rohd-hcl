// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// in_order_write_coalescing_buffer.dart
// Protocol-neutral storage and scheduling for coalesced writes.
//
// 2026 December 8
// Author: Desmond A. Kirkpatrick and Copilot

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Buffers byte-masked writes in first-allocation order.
///
/// The parent offers `enqueue` with `enqueueData`. When [canEnqueue] is
/// high, the request merges into the oldest eligible matching word or
/// occupies a new tail entry. Enabled bytes replace retained bytes, and the
/// byte enables are unioned. Addresses identify words, not bytes.
///
/// `drainEnable` allows the head to be offered. An offered head cannot be
/// merged into, even on its consume edge. With a runtime `consumeHead`, an
/// offered head stays visible and unchanged until consumed, even if
/// `drainEnable` goes low. Without that control, every offer is consumed on
/// its first edge. Reset and optional destructive flush cancel any offer.
///
/// A same-cycle consume can make room for a new tail entry while full.
/// There is no empty-buffer bypass.
/// {@category Memory}
class InOrderWriteCoalescingBuffer extends Module {
  /// Maximum number of retained writes.
  final int capacity;

  /// Width of one buffered write address.
  int get addrWidth => head.addrWidth;

  /// Width of one buffered write word.
  int get dataWidth => head.dataWidth;

  /// Byte lanes in one buffered write.
  int get byteCount => head.byteEnable.width;

  /// Whether the current enqueue action can be taken.
  Logic get canEnqueue => output('canEnqueue');

  /// Whether [head] is offered for consumption.
  Logic get headValid => output('headValid');

  /// Oldest word and byte enables from retained storage.
  late final ByteMaskedWriteRequest head;

  /// Number of retained entries.
  Logic get occupancy => output('occupancy');

  /// High when no entry is retained.
  Logic get empty => output('empty');

  /// High when every slot is occupied.
  Logic get full => output('full');

  /// High when a taken enqueue merges into an existing entry.
  Logic get coalescedWrite => output('coalescedWrite');

  /// High when a taken enqueue allocates a tail entry.
  Logic get allocatedWrite => output('allocatedWrite');

  /// One match bit per physical slot for the supplied write word address.
  Logic get addressMatchMask => output('addressMatchMask');

  /// High when the offered enqueue matches an already exposed head.
  Logic get coalesceBlockedByHead => output('coalesceBlockedByHead');

  /// Creates an action-driven, in-order coalescer.
  InOrderWriteCoalescingBuffer({
    required Logic clk,
    required Logic reset,
    required Logic enqueue,
    required ByteMaskedWriteRequest enqueueData,
    required Logic drainEnable,
    required this.capacity,
    StaticOrRuntimeParameter? consumeHead,
    Logic? flush,
    super.name = 'in_order_write_coalescing_buffer',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'InOrderWriteCoalescingBuffer_C${capacity}_'
            'A${enqueueData.addrWidth}_D${enqueueData.dataWidth}_'
            '${flush == null ? 'NoFlush' : 'Flush'}_',
            [enqueueData],
            suffix: scheduledTransferSuffix(consumeHead, 'Scheduled'),
          ),
        ) {
    if (capacity < 1) {
      throw ArgumentError.value(capacity, 'capacity', 'Must be positive.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localFlush = flush == null ? Const(0) : addInput('flush', flush);
    final localEnqueue = addInput('enqueue', enqueue);
    final request = addTypedInput('enqueueData', enqueueData);
    final localDrainEnable = addInput('drainEnable', drainEnable);
    final consume =
        resolveTransferControl(consumeHead, name: 'consumeHead').getLogic(this);
    final storageReset = localReset | localFlush;

    final occupancyWidth = widthFor(capacity + 1);
    final pointerWidth = widthFor(capacity);
    final occupancyRegister = Logic(
      name: 'stored_count',
      width: occupancyWidth,
    );
    final retainedOffer =
        transferIsRetained(consumeHead) ? Logic(name: 'retained_offer') : null;
    final bank = TypedLogicArray<ByteMaskedWriteRequest, LogicValue>(
      [capacity],
      ({name}) => cloneTypedPayload(request, name: name),
      name: 'entries',
    );
    final entries = bank.arrayElements;
    final entryValid = [
      for (var slot = 0; slot < capacity; slot++)
        Logic(name: 'entry_valid_$slot'),
    ];

    head = addTypedPayloadOutput(this, 'head', request);
    addOutput('headValid') <=
        occupancyRegister.neq(0) &
            (localDrainEnable | (retainedOffer ?? Const(0))) &
            ~storageReset;
    final dequeue = headValid & consume;
    Logic pointer(Logic increment, String name) => capacity == 1
        ? Const(0)
        : CircularPointer(
            localClk,
            storageReset,
            increment,
            slots: capacity,
            name: name,
          ).pointer;

    final readPointer = pointer(dequeue, 'read_pointer');
    final addressMatches = [
      for (var slot = 0; slot < capacity; slot++)
        entryValid[slot] & entries[slot].address.eq(request.address),
    ];
    var headData = entries.first.packed;
    var headAddressMatch = addressMatches.first;
    for (var slot = capacity - 1; slot >= 0; slot--) {
      final isHead = readPointer.eq(slot);
      headData = mux(isHead, entries[slot].packed, headData);
      headAddressMatch = mux(isHead, addressMatches[slot], headAddressMatch);
    }
    connectPackedPayload(head, headData);

    var selectedSlot = Logic.from(Const(0, width: pointerWidth));
    var selectedMatch = Logic.from(Const(0));
    final eligibleMatches = [
      for (var slot = 0; slot < capacity; slot++)
        addressMatches[slot] & ~(headValid & readPointer.eq(slot)),
    ];
    for (var age = capacity - 1; age >= 0; age--) {
      for (var base = capacity - 1; base >= 0; base--) {
        final slot = (base + age) % capacity;
        final candidate = readPointer.eq(base) & eligibleMatches[slot];
        selectedSlot =
            mux(candidate, Const(slot, width: pointerWidth), selectedSlot);
        selectedMatch = selectedMatch | candidate;
      }
    }

    addOutput('canEnqueue') <=
        (selectedMatch | occupancyRegister.lt(capacity) | dequeue) &
            ~storageReset;
    final accepted = localEnqueue & canEnqueue;
    final coalesce = accepted & selectedMatch;
    final allocate = accepted & ~selectedMatch;
    final writePointer = pointer(allocate, 'write_pointer');
    final arithmeticWidth = occupancyWidth + 1;
    final nextOccupancy = occupancyRegister.zeroExtend(arithmeticWidth) -
        dequeue.zeroExtend(arithmeticWidth) +
        allocate.zeroExtend(arithmeticWidth);

    final mergers = [
      for (var slot = 0; slot < capacity; slot++)
        ProtectedMemoryWriteMerger(
          oldData: entries[slot].data,
          newData: request.data,
          laneMask: request.byteEnable,
          laneWidth: 8,
          name: 'merge_$slot',
        ),
    ];
    addOutput('occupancy', width: occupancyWidth) <= occupancyRegister;
    addOutput('empty') <= occupancyRegister.eq(0);
    addOutput('full') <= occupancyRegister.eq(capacity);
    addOutput('coalescedWrite') <= coalesce;
    addOutput('allocatedWrite') <= allocate;
    addOutput('addressMatchMask', width: capacity) <= addressMatches.rconcat();
    addOutput('coalesceBlockedByHead') <=
        localEnqueue & headValid & headAddressMatch;

    Sequential(localClk, reset: storageReset, resetValues: {
      occupancyRegister: 0,
      if (retainedOffer != null) retainedOffer: 0,
      for (final valid in entryValid) valid: 0,
      for (final entry in entries) entry: 0,
    }, [
      occupancyRegister < nextOccupancy.getRange(0, occupancyWidth),
      if (retainedOffer != null) retainedOffer < (headValid & ~dequeue),
      for (var slot = 0; slot < capacity; slot++)
        If(allocate & writePointer.eq(slot), then: [
          entryValid[slot] < 1,
          entries[slot] < request,
        ], orElse: [
          If(dequeue & readPointer.eq(slot), then: [
            entryValid[slot] < 0,
          ], orElse: [
            If(coalesce & selectedSlot.eq(slot), then: [
              entries[slot].data < mergers[slot].result,
              entries[slot].byteEnable <
                  (entries[slot].byteEnable | request.byteEnable),
            ]),
          ]),
        ]),
    ]);
  }
}
