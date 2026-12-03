// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_metadata_table_core.dart
// Protocol-neutral ordered multi-lane direct-index typed metadata storage.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/storage/register_file.dart';
import 'package:rohd_hcl/src/memory/storage/register_file_bank.dart';

String _bits(LogicValue value) => value.toRadixString(
      leadingZeros: true,
      includeWidth: false,
      sepChar: '',
    );

String _multiMetadataCoreDefinitionName<LogicType extends Logic>(
  int capacity,
  List<Tagged<LogicType>> writeData,
  int lookupCount,
  List<LogicValue>? writeMasks,
  LogicValue? resetValue,
  RegisterFileFunctor? storageImplementation,
) {
  final dataWidth = writeData.isEmpty ? 0 : writeData.first.data.width;
  final masks = writeMasks ??
      List<LogicValue>.filled(
          writeData.length, LogicValue.filled(dataWidth, LogicValue.one));
  final reset = resetValue ?? LogicValue.filled(dataWidth, LogicValue.zero);
  return 'MultiMetadataTable_'
      'C${capacity}_W${writeData.length}_Q${lookupCount}_'
      'T${writeData.isEmpty ? 0 : writeData.first.tag.width}_D${dataWidth}_'
      'M${masks.map(_bits).join()}_R${_bits(reset)}_'
      '${payloadShapesIdentity(writeData)}'
      '${storageImplementation == null ? '' : '_'}'
      '${storageImplementation?.identity ?? ''}';
}

/// Stores typed metadata at direct-indexed tags under ordered write actions.
///
/// The parent drives one `writes` action per lane with its `writeData`
/// entry. A write has no admission condition: it is taken in the cycle it is
/// offered and updates the entry named by its tag. A write whose tag is
/// outside [capacity] changes no entry and is reported on [invalidWrites].
///
/// On one edge the lanes apply in order, so a later lane replaces an earlier
/// write to the same tag. A lane's static [writeMasks] value selects the bits
/// that lane replaces; the remaining bits keep the value left by the earlier
/// lanes. Omitted masks select every metadata bit.
///
/// [entryData] and [lookupData] depend combinationally on every write action
/// and payload of the current cycle; [registeredEntryData] and
/// [registeredLookupData] show only the registered state, which changes on
/// the next clock edge. Synchronous `reset` loads [resetValue] into every
/// entry. The table has no allocation or lifetime policy.
/// {@category Flow Control}
class MultiMetadataTable<LogicType extends Logic> extends Module {
  /// Number of directly indexed metadata entries.
  final int capacity;

  /// Width required to identify every entry.
  final int tagWidth;

  /// Number of ordered metadata-write lanes.
  final int writeLaneCount;

  /// Number of combinational metadata lookup ports.
  final int lookupCount;

  /// Static bit-write mask for each ordered write lane.
  final List<LogicValue> writeMasks;

  /// Value loaded into every metadata entry by reset.
  final LogicValue resetValue;

  /// Metadata for every entry after same-cycle writes.
  late final List<LogicType> entryData;

  /// Registered metadata for every entry before current writes.
  late final List<LogicType> registeredEntryData;

  /// Metadata selected by every lookup tag after same-cycle writes.
  ///
  /// An out-of-range lookup tag selects zero.
  late final List<LogicType> lookupData;

  /// Registered metadata selected by every lookup tag before current writes.
  ///
  /// Use this for write predicates that compare an update against stored
  /// metadata, avoiding feedback through [lookupData].
  late final List<LogicType> registeredLookupData;

  /// One bit per offered write whose tag is outside the configured domain.
  Logic get invalidWrites => output('invalidWrites');

  /// One bit per lookup tag outside the configured domain.
  Logic get invalidLookups => output('invalidLookups');

  /// Creates typed, ordered, direct-indexed metadata storage driven by
  /// explicit write actions.
  ///
  /// The first `writeData` entry declares the stored schema; every other lane
  /// must be compatible with it. [storageImplementation] selects the entry
  /// backing; the default is synthesizable flop state.
  MultiMetadataTable({
    required Logic clk,
    required Logic reset,
    required List<Logic> writes,
    required List<Tagged<LogicType>> writeData,
    required List<Logic> lookupTags,
    required this.capacity,
    List<LogicValue>? writeMasks,
    LogicValue? resetValue,
    RegisterFileFunctor? storageImplementation,
    super.name = 'multi_metadata_table',
  })  : tagWidth = writeData.isEmpty ? 0 : writeData.first.tag.width,
        writeLaneCount = writes.length,
        lookupCount = lookupTags.length,
        writeMasks = writeMasks ??
            List<LogicValue>.filled(
              writes.length,
              LogicValue.filled(
                writeData.isEmpty ? 0 : writeData.first.data.width,
                LogicValue.one,
              ),
            ),
        resetValue = resetValue ??
            LogicValue.filled(
              writeData.isEmpty ? 0 : writeData.first.data.width,
              LogicValue.zero,
            ),
        super(
          definitionName: _multiMetadataCoreDefinitionName(
            capacity,
            writeData,
            lookupTags.length,
            writeMasks,
            resetValue,
            storageImplementation,
          ),
        ) {
    if (capacity < 1 || writeLaneCount < 1 || lookupCount < 1) {
      throw ArgumentError(
          'Capacity, write lanes, and lookup ports must be positive.');
    }
    if (writeData.length != writeLaneCount) {
      throw ArgumentError('Every write action requires its tagged payload.');
    }
    final minimumTagWidth = max(1, capacity.log2Ceil);
    final dataWidth = writeData.first.data.width;
    if (tagWidth < minimumTagWidth ||
        writeData.any((write) =>
            write.tag.width != tagWidth || write.data.width != dataWidth) ||
        this.writeMasks.length != writeLaneCount ||
        this.writeMasks.any((mask) => mask.width != dataWidth) ||
        this.resetValue.width != dataWidth ||
        lookupTags.any((tag) => tag.width != tagWidth)) {
      throw ArgumentError(
          'Write tags, metadata widths, masks, reset value, and lookup tags '
          'must match capacity.');
    }
    if (!rohdPayloadsCompatible(writeData.map((write) => write.data),
        ignoreConstantNames: true)) {
      throw ArgumentError('Metadata write payloads must be compatible.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localLookupTags = [
      for (var port = 0; port < lookupCount; port++)
        addInput('lookupTag$port', lookupTags[port], width: tagWidth),
    ];
    final localWrites = [
      for (var lane = 0; lane < writeLaneCount; lane++)
        addInput('write$lane', writes[lane]),
    ];
    final localWriteData = [
      for (var lane = 0; lane < writeLaneCount; lane++)
        addTypedInput('writeData$lane', writeData[lane]),
    ];
    final schema = localWriteData.first.data;

    entryData = [
      for (var index = 0; index < capacity; index++)
        addTypedPayloadOutput(this, 'entryData$index', schema),
    ];
    registeredEntryData = [
      for (var index = 0; index < capacity; index++)
        addTypedPayloadOutput(this, 'registeredEntryData$index', schema),
    ];
    lookupData = [
      for (var port = 0; port < lookupCount; port++)
        addTypedPayloadOutput(this, 'lookupData$port', schema),
    ];
    registeredLookupData = [
      for (var port = 0; port < lookupCount; port++)
        addTypedPayloadOutput(this, 'registeredLookupData$port', schema),
    ];
    addOutput('invalidWrites', width: writeLaneCount);
    addOutput('invalidLookups', width: lookupCount);

    final stored = [
      for (var index = 0; index < capacity; index++)
        schema.cloneTyped(name: '${name}_metadata_$index'),
    ];
    final fillsTagSpace = capacity == (1 << tagWidth);
    Logic inRange(Logic tag, String operation) => fillsTagSpace
        ? Const(1)
        : tag
            .lt(Const(capacity, width: tagWidth))
            .named('${name}_${operation}_in_range');

    final acceptedWrites = [
      for (var lane = 0; lane < writeLaneCount; lane++)
        (localWrites[lane] & inRange(localWriteData[lane].tag, 'write_$lane'))
            .named('${name}_write_${lane}_accepted'),
    ];
    var updatedStored = <Logic>[...stored];
    for (var lane = 0; lane < writeLaneCount; lane++) {
      final mask = Const(this.writeMasks[lane]);
      updatedStored = [
        for (var index = 0; index < capacity; index++)
          mux(
            acceptedWrites[lane] & localWriteData[lane].tag.eq(index),
            (localWriteData[lane].data & mask) | (updatedStored[index] & ~mask),
            updatedStored[index],
          ).named('${name}_metadata_${index}_after_write_$lane'),
      ];
    }

    invalidWrites <=
        [
          for (var lane = 0; lane < writeLaneCount; lane++)
            localWrites[lane] &
                ~inRange(localWriteData[lane].tag, 'write_$lane'),
        ].rconcat();
    for (var index = 0; index < capacity; index++) {
      entryData[index] <= updatedStored[index];
      registeredEntryData[index] <= stored[index];
    }

    final invalidLookupBits = <Logic>[];
    for (var port = 0; port < lookupCount; port++) {
      Logic selected = Const(0, width: dataWidth);
      Logic registeredSelected = Const(0, width: dataWidth);
      for (var index = capacity - 1; index >= 0; index--) {
        selected = mux(
          localLookupTags[port].eq(index),
          updatedStored[index],
          selected,
        ).named('${name}_lookup_${port}_through_$index');
        registeredSelected = mux(
          localLookupTags[port].eq(index),
          stored[index],
          registeredSelected,
        ).named('${name}_registered_lookup_${port}_through_$index');
      }
      final range = inRange(localLookupTags[port], 'lookup_$port');
      lookupData[port] <= selected;
      registeredLookupData[port] <= registeredSelected;
      invalidLookupBits.add(~range);
    }
    invalidLookups <= invalidLookupBits.rconcat();

    if (storageImplementation == null) {
      Sequential(localClk, reset: localReset, resetValues: {
        for (final entry in stored) entry: this.resetValue,
      }, [
        for (var index = 0; index < capacity; index++)
          stored[index] < updatedStored[index],
      ]);
    } else {
      connectRegisterFileBank(
        clk: localClk,
        reset: localReset,
        current: stored,
        next: updatedStored,
        resetValues: List.filled(capacity, this.resetValue),
        implementation: storageImplementation,
        name: '${name}_storage',
      );
    }
  }
}
