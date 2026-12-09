// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_multi_tagged_completion_table.dart
// Multiport direct-index completion storage.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

String _multiCompletionTableDefinitionName<LogicType extends Logic>(
        int capacity,
        List<ReadyValidInterface<Tagged<LogicType>>> writes,
        int lookupCount,
        RegisterFileFunctor? metadataStorageImplementation) =>
    'ReadyValidMultiTaggedCompletionTable_C${capacity}_'
    'W${writes.length}_Q${lookupCount}_D${writes.first.data.data.width}_'
    '${payloadShapesIdentity(writes.map((write) => write.data))}'
    '${metadataStorageImplementation == null ? '' : '_'}'
    '${metadataStorageImplementation?.identity ?? ''}';

/// Ordered multiwrite and parallel completion-lookup contract.
///
/// Implementations must preserve combinational lookup and the documented
/// release, write, and cancellation precedence. A synchronous-memory
/// implementation therefore needs explicit banking, buffering, or prefetching
/// rather than silently adding lookup latency.
/// {@category Flow Control}
abstract class MultiTaggedCompletionTable<LogicType extends Logic>
    extends Module implements StateTransactionCapabilityProvider {
  /// Number of directly indexed completion entries.
  int get capacity;

  /// Width required to identify every entry.
  int get tagWidth;

  /// Number of ordered completion-write lanes.
  int get writeLaneCount;

  /// Number of independent combinational lookup ports.
  int get lookupCount;

  @override
  StateTransactionCapabilities get stateTransactionCapabilities;

  /// Ordered single-beat completion writes.
  List<ReadyValidInterface<Tagged<LogicType>>> get writes;

  /// Transaction releasing selected completed tags.
  ReadyValidInterface<Logic> get releaseMask;

  /// Transaction canceling selected tags after same-cycle writes.
  ReadyValidInterface<Logic> get cancellationMask;

  /// Completion data selected by each lookup tag.
  List<LogicType> get lookupData;

  /// One registered-valid result per lookup tag.
  Logic get lookupValid;

  /// One registered occupancy bit per completion tag.
  Logic get occupiedTags;

  /// Occupancy after accepted release, write, and cancellation updates.
  Logic get occupiedTagsAfterUpdates;

  /// Number of registered completion entries.
  Logic get occupancy;

  /// High when no completion is retained.
  Logic get empty;

  /// High when every completion tag is retained.
  Logic get full;

  /// One bit per accepted out-of-range write.
  Logic get invalidWrites;

  /// One bit per accepted write replacing registered or earlier-lane state.
  Logic get duplicateWrites;

  /// Requested release bits without registered completion state.
  Logic get releaseUnoccupiedMask;

  /// Requested cancellation bits without post-write completion state.
  Logic get cancelUnoccupiedMask;

  /// One bit per out-of-range lookup tag.
  Logic get invalidLookups;

  /// Creates a completion-storage implementation.
  MultiTaggedCompletionTable({required super.definitionName, super.name});
}

/// Builds one multiport completion-storage implementation.
typedef MultiTaggedCompletionTableBuilder<LogicType extends Logic>
    = MultiTaggedCompletionTable<LogicType> Function({
  required Logic clk,
  required Logic reset,
  required List<ReadyValidInterface<Tagged<LogicType>>> writes,
  required ReadyValidInterface<Logic> releaseMask,
  required ReadyValidInterface<Logic> cancellationMask,
  required List<Logic> lookupTags,
  required int capacity,
  required String name,
});

/// Late-bound implementation of multiport completion storage.
class MultiTaggedCompletionTableFunctor<LogicType extends Logic> {
  // The public call boundary retains the payload type and its runtime check.
  // ignore: unsafe_variance
  final MultiTaggedCompletionTableBuilder<LogicType> _build;

  /// Stable SystemVerilog-safe implementation identity.
  final String identity;

  /// Snapshot and restore behavior of this storage implementation.
  final StateTransactionCapabilities stateTransactions;

  /// Creates a named completion-storage functor.
  const MultiTaggedCompletionTableFunctor(
    this.identity,
    this._build, {
    this.stateTransactions = StateTransactionCapabilities.unsupported,
  });

  /// Instantiates the selected completion-storage implementation.
  MultiTaggedCompletionTable<LogicType> call({
    required Logic clk,
    required Logic reset,
    required List<ReadyValidInterface<Tagged<LogicType>>> writes,
    required ReadyValidInterface<Logic> releaseMask,
    required ReadyValidInterface<Logic> cancellationMask,
    required List<Logic> lookupTags,
    required int capacity,
    required String name,
  }) =>
      _build(
        clk: clk,
        reset: reset,
        writes: writes,
        releaseMask: releaseMask,
        cancellationMask: cancellationMask,
        lookupTags: lookupTags,
        capacity: capacity,
        name: name,
      );
}

/// Creates the direct-index flop completion-storage functor.
MultiTaggedCompletionTableFunctor<LogicType>
    readyValidMultiTaggedCompletionTableFunctor<LogicType extends Logic>(
            {RegisterFileFunctor? metadataStorageImplementation}) =>
        MultiTaggedCompletionTableFunctor(
          metadataStorageImplementation == null
              ? 'flopDirect'
              : 'metadata_${metadataStorageImplementation.identity}',
          (
                  {required clk,
                  required reset,
                  required writes,
                  required releaseMask,
                  required cancellationMask,
                  required lookupTags,
                  required capacity,
                  required name}) =>
              ReadyValidMultiTaggedCompletionTable(
            clk: clk,
            reset: reset,
            writes: writes,
            releaseMask: releaseMask,
            cancellationMask: cancellationMask,
            lookupTags: lookupTags,
            capacity: capacity,
            metadataStorageImplementation: metadataStorageImplementation,
            name: name,
          ),
        );

/// Stores one single-beat completion per bounded tag with multiple ports.
///
/// Accepted [releaseMask] bits clear registered entries first. Ordered [writes]
/// then allocate or replace entries, with later lanes winning same-tag data
/// collisions. Accepted [cancellationMask] bits clear state last, including a
/// completion written on the same edge. This precedence supports retirement
/// plus immediate tag reuse while ensuring recovery drops concurrent stale
/// results.
///
/// Every write offer is consumed. Invalid and duplicate writes are reported;
/// they do not backpressure unrelated lanes. Lookup is combinational over
/// registered state and deliberately has no same-cycle write bypass.
///
/// Payload writes use [ReadyValidMultiMetadataTable]. Release and cancellation
/// clear occupancy, not payload bits; metadata remains until overwritten or
/// reset.
/// {@category Flow Control}
class ReadyValidMultiTaggedCompletionTable<LogicType extends Logic>
    extends MultiTaggedCompletionTable<LogicType> {
  @override
  StateTransactionCapabilities get stateTransactionCapabilities =>
      StateTransactionCapabilities.unsupported;

  /// Number of directly indexed completion entries.
  @override
  final int capacity;

  /// Width required to identify every entry.
  @override
  final int tagWidth;

  /// Number of ordered completion-write lanes.
  @override
  final int writeLaneCount;

  /// Number of independent combinational lookup ports.
  @override
  final int lookupCount;

  /// Ordered single-beat completion writes.
  @override
  late final List<ReadyValidInterface<Tagged<LogicType>>> writes;

  /// Transaction releasing selected completed tags.
  @override
  late final ReadyValidInterface<Logic> releaseMask;

  /// Transaction canceling selected tags after same-cycle writes.
  @override
  late final ReadyValidInterface<Logic> cancellationMask;

  /// Completion data selected by each lookup tag.
  @override
  late final List<LogicType> lookupData;

  /// One registered-valid result per lookup tag.
  @override
  Logic get lookupValid => output('lookupValid');

  /// One registered occupancy bit per completion tag.
  @override
  Logic get occupiedTags => output('occupiedTags');

  /// Occupancy after accepted release, write, and cancellation updates.
  @override
  Logic get occupiedTagsAfterUpdates => output('occupiedTagsAfterUpdates');

  /// Number of registered completion entries.
  @override
  Logic get occupancy => output('occupancy');

  /// High when no completion is retained.
  @override
  Logic get empty => output('empty');

  /// High when every completion tag is retained.
  @override
  Logic get full => output('full');

  /// One bit per accepted out-of-range write.
  @override
  Logic get invalidWrites => output('invalidWrites');

  /// One bit per accepted write replacing registered or earlier-lane state.
  @override
  Logic get duplicateWrites => output('duplicateWrites');

  /// Requested release bits without registered completion state.
  @override
  Logic get releaseUnoccupiedMask => output('releaseUnoccupiedMask');

  /// Requested cancellation bits without post-write completion state.
  @override
  Logic get cancelUnoccupiedMask => output('cancelUnoccupiedMask');

  /// One bit per out-of-range lookup tag.
  @override
  Logic get invalidLookups => output('invalidLookups');

  /// Creates a multiport direct-index completion table.
  ReadyValidMultiTaggedCompletionTable(
      {required Logic clk,
      required Logic reset,
      required List<ReadyValidInterface<Tagged<LogicType>>> writes,
      required ReadyValidInterface<Logic> releaseMask,
      required ReadyValidInterface<Logic> cancellationMask,
      required List<Logic> lookupTags,
      required this.capacity,
      RegisterFileFunctor? metadataStorageImplementation,
      super.name = 'ready_valid_multi_tagged_completion_table'})
      : tagWidth = writes.isEmpty ? 0 : writes.first.data.tag.width,
        writeLaneCount = writes.length,
        lookupCount = lookupTags.length,
        super(
            definitionName: writes.isEmpty
                ? 'ReadyValidMultiTaggedCompletionTable_Invalid'
                : _multiCompletionTableDefinitionName(capacity, writes,
                    lookupTags.length, metadataStorageImplementation)) {
    if (capacity < 1 || writeLaneCount < 1 || lookupCount < 1) {
      throw ArgumentError(
          'Capacity and write and lookup lane counts must be positive.');
    }
    final minimumTagWidth = max(1, capacity.log2Ceil);
    final dataWidth = writes.first.data.data.width;
    if (tagWidth < minimumTagWidth ||
        writes.any((write) =>
            write.data.tag.width != tagWidth ||
            write.data.data.width != dataWidth) ||
        releaseMask.data.width != capacity ||
        cancellationMask.data.width != capacity ||
        lookupTags.any((tag) => tag.width != tagWidth)) {
      throw ArgumentError(
          'Write, mask, data, and lookup shapes must match capacity.');
    }
    if (!rohdPayloadsCompatible(writes.map((write) => write.data.data),
        ignoreConstantNames: true)) {
      throw ArgumentError('Completion write payloads must be compatible.');
    }
    for (final write in writes) {
      write.requireProviderComposableWith(ReadyValidContract.validThenReady,
          consumerName: name);
    }
    releaseMask.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    cancellationMask.requireProviderComposableWith(
        ReadyValidContract.readyAndValid,
        consumerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localLookupTags = [
      for (var port = 0; port < lookupCount; port++)
        addInput('lookupTag$port', lookupTags[port], width: tagWidth)
    ];
    this.writes = [
      for (var lane = 0; lane < writeLaneCount; lane++)
        addPairInterface(writes[lane], PairRole.consumer,
            uniquify: (original) => 'write_${lane}_$original')
    ];
    this.releaseMask = addPairInterface(releaseMask, PairRole.consumer,
        uniquify: (original) => 'release_mask_$original');
    this.cancellationMask = addPairInterface(
        cancellationMask, PairRole.consumer,
        uniquify: (original) => 'cancellation_mask_$original');
    this.releaseMask.ready <= Const(1);
    this.cancellationMask.ready <= Const(1);

    lookupData = [
      for (var port = 0; port < lookupCount; port++)
        addTypedPayloadOutput(
            this, 'lookupData$port', this.writes.first.data.data)
    ];
    addOutput('lookupValid', width: lookupCount);
    addOutput('occupiedTags', width: capacity);
    addOutput('occupiedTagsAfterUpdates', width: capacity);
    final countWidth = max(1, (capacity + 1).log2Ceil);
    addOutput('occupancy', width: countWidth);
    addOutput('empty');
    addOutput('full');
    addOutput('invalidWrites', width: writeLaneCount);
    addOutput('duplicateWrites', width: writeLaneCount);
    addOutput('releaseUnoccupiedMask', width: capacity);
    addOutput('cancelUnoccupiedMask', width: capacity);
    addOutput('invalidLookups', width: lookupCount);

    final occupied = [
      for (var index = 0; index < capacity; index++)
        Logic(name: '${name}_occupied_$index')
    ];
    final metadata = ReadyValidMultiMetadataTable(
      clk: localClk,
      reset: localReset,
      writes: this.writes,
      lookupTags: localLookupTags,
      capacity: capacity,
      storageImplementation: metadataStorageImplementation,
      name: '${name}_metadata',
    );
    final stored = metadata.registeredEntryData;
    final acceptedRelease = mux(this.releaseMask.accepted,
            this.releaseMask.data, Const(0, width: capacity))
        .named('${name}_accepted_release');
    final acceptedCancellation = mux(this.cancellationMask.accepted,
            this.cancellationMask.data, Const(0, width: capacity))
        .named('${name}_accepted_cancellation');
    var updatedOccupied = [
      for (var index = 0; index < capacity; index++)
        (occupied[index] & ~acceptedRelease[index])
            .named('${name}_occupied_${index}_after_release')
    ];
    final capacityFillsTagSpace = capacity == (1 << tagWidth);
    Logic inRange(Logic tag, String operation) => capacityFillsTagSpace
        ? Const(1)
        : tag
            .lt(Const(capacity, width: tagWidth))
            .named('${name}_${operation}_in_range');
    Logic selectBit(List<Logic> bits, Logic tag, String operation) {
      Logic selected = Const(0);
      for (var index = capacity - 1; index >= 0; index--) {
        selected = mux(tag.eq(index), bits[index], selected)
            .named('${name}_${operation}_through_$index');
      }
      return selected;
    }

    final invalidWriteBits = <Logic>[];
    final duplicateWriteBits = <Logic>[];
    for (var lane = 0; lane < writeLaneCount; lane++) {
      final range = inRange(this.writes[lane].data.tag, 'write_$lane');
      final accepted = (this.writes[lane].accepted & range)
          .named('${name}_write_${lane}_accepted');
      final wasOccupied = selectBit(
          updatedOccupied, this.writes[lane].data.tag, 'write_${lane}_state');
      invalidWriteBits.add(this.writes[lane].accepted & ~range);
      duplicateWriteBits.add(accepted & wasOccupied);
      final entries = [
        for (var index = 0; index < capacity; index++)
          accepted & this.writes[lane].data.tag.eq(index)
      ];
      updatedOccupied = [
        for (var index = 0; index < capacity; index++)
          (updatedOccupied[index] | entries[index])
              .named('${name}_occupied_${index}_after_write_$lane')
      ];
    }
    final occupiedBeforeCancellation = updatedOccupied.rconcat();
    final nextOccupied = [
      for (var index = 0; index < capacity; index++)
        (updatedOccupied[index] & ~acceptedCancellation[index])
            .named('${name}_next_occupied_$index')
    ];

    final lookupValidBits = <Logic>[];
    final invalidLookupBits = <Logic>[];
    for (var port = 0; port < lookupCount; port++) {
      final range = inRange(localLookupTags[port], 'lookup_$port');
      lookupValidBits.add(
          range & selectBit(occupied, localLookupTags[port], 'lookup_$port'));
      invalidLookupBits.add(~range);
      Logic selectedData = stored.last;
      for (var index = capacity - 2; index >= 0; index--) {
        selectedData =
            mux(localLookupTags[port].eq(index), stored[index], selectedData);
      }
      lookupData[port] <= selectedData;
    }
    lookupValid <= lookupValidBits.rconcat();
    invalidLookups <= invalidLookupBits.rconcat();
    occupiedTags <= occupied.rconcat();
    occupiedTagsAfterUpdates <= nextOccupied.rconcat();
    invalidWrites <= invalidWriteBits.rconcat();
    duplicateWrites <= duplicateWriteBits.rconcat();
    releaseUnoccupiedMask <= acceptedRelease & ~occupied.rconcat();
    cancelUnoccupiedMask <= acceptedCancellation & ~occupiedBeforeCancellation;
    final occupiedSum = occupied
        .map((bit) => bit.zeroExtend(countWidth))
        .reduce((left, right) => left + right)
        .named('${name}_occupancy_sum');
    occupancy <= occupiedSum;
    empty <= occupiedSum.eq(0);
    full <= occupiedSum.eq(capacity);

    Sequential(localClk, reset: localReset, resetValues: {
      for (final bit in occupied) bit: 0,
    }, [
      for (var index = 0; index < capacity; index++)
        occupied[index] < nextOccupied[index],
    ]);
  }
}
