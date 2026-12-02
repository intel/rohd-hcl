// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// head_metadata_cache.dart
// Small combinationally-read metadata cache for memory-backed queues.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Per-entry queue-head metadata used for single-cycle arbitration.
///
/// This is the conventional [HeadMetadataCache] entry: entry validity, a
/// successor index, a status-ready bit, and a response length.
/// {@category Memory}
class HeadMetadataEntry extends LogicStructure {
  /// High when the entry holds live metadata.
  Logic get valid => elements[0];

  /// Successor entry index.
  Logic get nextIndex => elements[1];

  /// High when the entry's status is ready for arbitration.
  Logic get statusReady => elements[2];

  /// Length of the entry's response.
  Logic get responseLength => elements[3];

  /// Width of [nextIndex].
  final int indexWidth;

  /// Width of [responseLength].
  final int responseLengthWidth;

  /// Creates a head metadata entry shape.
  HeadMetadataEntry({
    required this.indexWidth,
    required this.responseLengthWidth,
    String name = 'headMetadataEntry',
  }) : super([
          Logic(name: 'valid'),
          Logic(name: 'nextIndex', width: indexWidth),
          Logic(name: 'statusReady'),
          Logic(name: 'responseLength', width: responseLengthWidth),
        ], name: name) {
    if (indexWidth < 1 || responseLengthWidth < 1) {
      throw ArgumentError(
          'indexWidth and responseLengthWidth must be positive.');
    }
  }

  @override
  HeadMetadataEntry clone({String? name}) => HeadMetadataEntry(
      indexWidth: indexWidth,
      responseLengthWidth: responseLengthWidth,
      name: name ?? this.name);
}

/// Flop-backed per-entry metadata for single-cycle arbitration decisions.
///
/// Payload storage can live in a synchronous RAM while this compact cache
/// retains the state arbitration needs immediately, such as a
/// [HeadMetadataEntry]. The entry schema comes from `writeEntry`, and
/// [lookupEntry] preserves it. The lookup path is combinational and reads the
/// value stored before a same-cycle write; one entry can be synchronously
/// updated each cycle. Reset clears every entry to zero. Storage is a
/// one-write, one-read register file selected by `memoryConfiguration` or the
/// active [MemoryConfigurationScope], as described by
/// `resolveRegisterFileImplementation`; by default it is a [RegisterFile].
/// {@category Memory}
class HeadMetadataCache<T extends Logic> extends Module {
  /// Number of independently addressed metadata entries.
  final int entryCount;

  /// Width of an entry index.
  final int indexWidth;

  /// Metadata for the entry selected by `lookupIndex`.
  T get lookupEntry => output('lookupEntry') as T;

  /// Creates a single-write, combinational-read metadata cache.
  HeadMetadataCache({
    required Logic clk,
    required Logic reset,
    required Logic lookupIndex,
    required Logic writeEnable,
    required Logic writeIndex,
    required T writeEntry,
    required this.entryCount,
    MemoryConfiguration? memoryConfiguration,
    super.name = 'head_metadata_cache',
  })  : indexWidth = max(1, entryCount.log2Ceil),
        super(
          definitionName: schemaQualifiedDefinitionName(
              'HeadMetadataCache_E$entryCount'
              '${_storageSuffix(memoryConfiguration)}_',
              [writeEntry]),
        ) {
    if (entryCount < 1) {
      throw ArgumentError.value(entryCount, 'entryCount', 'Must be positive.');
    }
    if (lookupIndex.width != indexWidth || writeIndex.width != indexWidth) {
      throw ArgumentError(
        'Lookup and write indices must both be $indexWidth bits wide.',
      );
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localLookupIndex =
        addInput('lookupIndex', lookupIndex, width: indexWidth);
    final localWriteEnable = addInput('writeEnable', writeEnable);
    final localWriteIndex =
        addInput('writeIndex', writeIndex, width: indexWidth);
    final localWriteEntry = addTypedInput('writeEntry', writeEntry);

    final write = DataPortInterface<T>.typed(localWriteEntry, indexWidth);
    final read = DataPortInterface<T>.typed(localWriteEntry, indexWidth);
    write.en <= localWriteEnable;
    write.addr <= localWriteIndex;
    write.data <= localWriteEntry;
    read.en <= Const(1);
    read.addr <= localLookupIndex;
    final storage = resolveRegisterFileImplementation(
        memoryConfiguration: memoryConfiguration);
    if (storage == null) {
      RegisterFile<T>(
        localClk,
        localReset,
        [write],
        [read],
        entryCount: entryCount,
        name: '${name}_entries',
      );
    } else {
      storage(
        clk: localClk,
        reset: localReset,
        writePorts: [write],
        readPorts: [read],
        entryCount: entryCount,
        readUnderWrite: RegisterFileReadUnderWrite.readFirst,
        name: '${name}_entries',
      );
    }
    addTypedPayloadOutput(this, 'lookupEntry', localWriteEntry) <= read.data;
  }
}

String _storageSuffix(MemoryConfiguration? configuration) {
  final storage =
      resolveRegisterFileImplementation(memoryConfiguration: configuration);
  return storage == null ? '' : '_${storage.identity}';
}
