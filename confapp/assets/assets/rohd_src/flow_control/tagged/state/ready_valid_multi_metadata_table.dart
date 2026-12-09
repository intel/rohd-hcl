// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_multi_metadata_table.dart
// Ordered multi-lane direct-index typed metadata storage.
//
// 2026 September 24
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/multi_metadata_table_core.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/storage/register_file.dart';

String _multiMetadataDefinitionName<LogicType extends Logic>(
  int capacity,
  List<ReadyValidInterface<Tagged<LogicType>>> writes,
  int lookupCount,
  List<LogicValue>? writeMasks,
  LogicValue? resetValue,
  RegisterFileFunctor? storageImplementation,
) {
  final dataWidth = writes.isEmpty ? 0 : writes.first.data.data.width;
  final fullMask = LogicValue.filled(dataWidth, LogicValue.one);
  final masks = writeMasks ?? List<LogicValue>.filled(writes.length, fullMask);
  final reset = resetValue ?? LogicValue.filled(dataWidth, LogicValue.zero);
  String bits(LogicValue value) => value.toRadixString(
        leadingZeros: true,
        includeWidth: false,
        sepChar: '',
      );
  return 'ReadyValidMultiMetadataTable_'
      'C${capacity}_W${writes.length}_Q${lookupCount}_'
      'T${writes.isEmpty ? 0 : writes.first.data.tag.width}_D${dataWidth}_'
      'M${masks.map(bits).join()}_R${bits(reset)}_'
      '${payloadShapesIdentity(writes.map((write) => write.data))}'
      '${storageImplementation == null ? '' : '_'}'
      '${storageImplementation?.identity ?? ''}';
}

/// Ready/valid shell for [MultiMetadataTable].
///
/// Every [writes] lane is always ready, and every accepted lane updates one
/// entry. Later lanes replace earlier writes to the same tag. A lane's static
/// [writeMasks] value selects the bits that lane replaces; omitted masks
/// select every metadata bit. Both [entryData] and [lookupData] reflect all
/// accepted same-cycle writes, while the registered state changes on the next
/// clock edge. This table intentionally has no allocation or lifetime policy;
/// compose it with a scoreboard or a lifecycle tracker when metadata validity
/// must be tracked separately.
/// {@category Flow Control}
class ReadyValidMultiMetadataTable<LogicType extends Logic> extends Module {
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

  /// Ordered streams writing metadata at their tagged destination.
  late final List<ReadyValidInterface<Tagged<LogicType>>> writes;

  /// Metadata for every entry after accepted same-cycle writes.
  late final List<LogicType> entryData;

  /// Registered metadata for every entry before current writes.
  ///
  /// This provides a parallel snapshot for recovery scans and policies that
  /// must preserve nonblocking-assignment timing across the whole table.
  late final List<LogicType> registeredEntryData;

  /// Metadata selected by every lookup tag after accepted same-cycle writes.
  late final List<LogicType> lookupData;

  /// Registered metadata selected by every lookup tag before current writes.
  ///
  /// Use this for write-acceptance predicates that compare an update against
  /// already-stored metadata, avoiding feedback through [lookupData].
  late final List<LogicType> registeredLookupData;

  /// One bit per accepted write tag outside the configured domain.
  Logic get invalidWrites => output('invalidWrites');

  /// One bit per lookup tag outside the configured domain.
  Logic get invalidLookups => output('invalidLookups');

  /// Creates typed, ordered, direct-indexed metadata storage.
  ReadyValidMultiMetadataTable({
    required Logic clk,
    required Logic reset,
    required List<ReadyValidInterface<Tagged<LogicType>>> writes,
    required List<Logic> lookupTags,
    required this.capacity,
    List<LogicValue>? writeMasks,
    LogicValue? resetValue,
    RegisterFileFunctor? storageImplementation,
    super.name = 'ready_valid_multi_metadata_table',
  })  : tagWidth = writes.isEmpty ? 0 : writes.first.data.tag.width,
        writeLaneCount = writes.length,
        lookupCount = lookupTags.length,
        writeMasks = writeMasks ??
            List<LogicValue>.filled(
              writes.length,
              LogicValue.filled(
                writes.isEmpty ? 0 : writes.first.data.data.width,
                LogicValue.one,
              ),
            ),
        resetValue = resetValue ??
            LogicValue.filled(
              writes.isEmpty ? 0 : writes.first.data.data.width,
              LogicValue.zero,
            ),
        super(
          definitionName: _multiMetadataDefinitionName(
            capacity,
            writes,
            lookupTags.length,
            writeMasks,
            resetValue,
            storageImplementation,
          ),
        ) {
    for (final write in writes) {
      write.requireProviderComposableWith(ReadyValidContract.readyAndValid,
          consumerName: name);
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localLookupTags = [
      for (var port = 0; port < lookupCount; port++)
        addInput('lookupTag$port', lookupTags[port],
            width: lookupTags[port].width),
    ];
    this.writes = [
      for (var lane = 0; lane < writeLaneCount; lane++)
        addPairInterface(writes[lane], PairRole.consumer,
            uniquify: (original) => 'write_${lane}_$original'),
    ];

    final writeActions = [
      for (var lane = 0; lane < writeLaneCount; lane++)
        Logic(name: '${name}_write_$lane'),
    ];
    final writeData = [
      for (final write in this.writes) cloneTypedPayload(write.data),
    ];
    final core = MultiMetadataTable<LogicType>(
      clk: localClk,
      reset: localReset,
      writes: writeActions,
      writeData: writeData,
      lookupTags: localLookupTags,
      capacity: capacity,
      writeMasks: this.writeMasks,
      resetValue: this.resetValue,
      storageImplementation: storageImplementation,
      name: '${name}_core',
    );
    // The core takes every write, so each lane is always ready.
    for (var lane = 0; lane < writeLaneCount; lane++) {
      ReadyValidIngressAttachmentPolicy<Tagged<LogicType>>(
        supportsSameCycleReplacement: true,
        coreGatesAccept: true,
      ).attach(
        upstream: this.writes[lane],
        canAccept: Const(1),
        accept: writeActions[lane],
        payload: writeData[lane],
      );
    }

    final schema = this.writes.first.data.data;
    entryData = [
      for (var index = 0; index < capacity; index++)
        addTypedPayloadOutput(this, 'entryData$index', schema)
          ..gets(core.entryData[index]),
    ];
    registeredEntryData = [
      for (var index = 0; index < capacity; index++)
        addTypedPayloadOutput(this, 'registeredEntryData$index', schema)
          ..gets(core.registeredEntryData[index]),
    ];
    lookupData = [
      for (var port = 0; port < lookupCount; port++)
        addTypedPayloadOutput(this, 'lookupData$port', schema)
          ..gets(core.lookupData[port]),
    ];
    registeredLookupData = [
      for (var port = 0; port < lookupCount; port++)
        addTypedPayloadOutput(this, 'registeredLookupData$port', schema)
          ..gets(core.registeredLookupData[port]),
    ];
    addOutput('invalidWrites', width: writeLaneCount) <= core.invalidWrites;
    addOutput('invalidLookups', width: lookupCount) <= core.invalidLookups;
  }
}
