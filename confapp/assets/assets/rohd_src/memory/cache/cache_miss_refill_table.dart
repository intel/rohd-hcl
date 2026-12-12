// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// cache_miss_refill_table.dart
// Coalesced cache misses with tagged backing reads and retained refills.
//
// 2026 December 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Block-addressed reads from a cache and single-beat refills from its backing
/// store. The store echoes the miss tag, not the client transaction token.
/// Both channels hold an offer until accepted; returns may overtake.
/// {@category Memory}
@experimental
class CacheRefillPorts<T extends Logic, M extends Logic> extends PairInterface {
  /// Cache to store: full block address and its reserved miss tag.
  final IrrevocableReadyValidInterface<Tagged<Logic>> requests;

  /// Store to cache: returned line and the corresponding request tag.
  final IrrevocableReadyValidInterface<Tagged<CacheBackingLine<T, M>>>
      responses;

  /// Creates matching request and response channels.
  CacheRefillPorts({
    required int addrWidth,
    required int tagWidth,
    required T dataSchema,
    required M lineMetadataSchema,
  })  : requests = IrrevocableReadyValidInterface(Tagged(
            Logic(name: 'blockAddress', width: addrWidth),
            tagWidth: tagWidth)),
        responses = IrrevocableReadyValidInterface(Tagged(
            CacheBackingLine(
                dataSchema: dataSchema, lineMetadataSchema: lineMetadataSchema),
            tagWidth: tagWidth)) {
    addSubInterface('request', requests, uniquify: (s) => 'request_$s');
    addSubInterface('refill', responses,
        reverse: true, uniquify: (s) => 'refill_$s');
  }

  @override
  CacheRefillPorts<T, M> clone() => CacheRefillPorts(
      addrWidth: requests.data.data.width,
      tagWidth: requests.data.tagWidth,
      dataSchema: responses.data.data.data,
      lineMetadataSchema: responses.data.data.lineMetadata);
}

/// Acquires miss references by block address and retains a refill per tag.
///
/// Every [acquired] reference needs one replay and one release. The caller
/// retains the individual replay requests; this table owns only their count
/// and common line. A new allocation registers one irrevocable backing read.
/// A completed selected line remains available until its final release.
/// Synchronous reset discards all reservations; reset or drain the peer too.
/// {@category Memory}
@experimental
class CacheMissRefillTable<T extends Logic, M extends Logic> extends Module {
  /// An offered miss acquired a new or existing entry on this edge.
  Logic get acquired => output('acquired');

  /// Tag associated with the accepted miss, meaningful while [acquired].
  Logic get acquiredTag => output('acquiredTag');

  /// The accepted miss joined an existing reservation.
  Logic get merged => output('merged');

  /// The offered block address already has an outstanding reservation.
  Logic get pendingBlock => output('pendingBlock');

  /// Bitmap of refills available to the installation/replay scheduler.
  Logic get completedTags => output('completedTags');

  /// The selected tag has returned and its line is available.
  Logic get selectedValid => output('selectedValid');

  /// Line for the selected tag, meaningful only while [selectedValid].
  late final CacheBackingLine<T, M> selectedLine;

  /// One selected reference was released; this has priority over acquisition.
  Logic get released => output('released');

  /// This release removed the final reference and freed its tag.
  Logic get reclaimed => output('reclaimed');

  /// An offered response does not name an issued, still-awaited tag.
  Logic get unexpectedRefill => output('unexpectedRefill');

  /// Creates a miss table with one issue register and one line per entry.
  ///
  /// `acceptRefill` may pause the return channel independently of replay.
  /// A response may first transfer on the edge after its request transfers.
  CacheMissRefillTable({
    required Logic clk,
    required Logic reset,
    required Logic acquire,
    required Logic blockAddress,
    required Logic selectedTag,
    required Logic release,
    required Logic acceptRefill,
    required CacheRefillPorts<T, M> backing,
    required int capacity,
    required int maximumMerges,
    MemoryConfiguration? memoryConfiguration,
    super.name = 'cache_miss_refill_table',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
              'CacheMissRefillTable_C${capacity}_M${maximumMerges}_'
              '${resolveRegisterFileImplementation(
                    memoryConfiguration: memoryConfiguration,
                  )?.identity ?? 'flop'}_',
              [backing.requests.data, backing.responses.data]),
        ) {
    final tagWidth = max(1, (capacity - 1).bitLength);
    if (capacity < 1 ||
        maximumMerges < 1 ||
        selectedTag.width != tagWidth ||
        backing.requests.data.tagWidth != tagWidth ||
        backing.requests.data.data.width != blockAddress.width) {
      throw ArgumentError('Miss capacity, tag or block address mismatch.');
    }
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    acquire = addInput('acquire', acquire);
    release = addInput('releaseReference', release);
    acceptRefill = addInput('acceptRefill', acceptRefill);
    blockAddress =
        addInput('blockAddress', blockAddress, width: blockAddress.width);
    selectedTag = addInput('selectedTag', selectedTag, width: tagWidth);
    final request = addPairInterface(backing.requests, PairRole.provider,
        uniquify: (s) => 'request_$s');
    final refill = addPairInterface(backing.responses, PairRole.consumer,
        uniquify: (s) => 'refill_$s');

    final takeMiss = Logic();
    final takeRelease = Logic();
    final pending = Logic(name: 'issuePending');
    final table = MissStatusTableController(
        clk: clk,
        reset: reset,
        acquireEnable: takeMiss,
        acquireLineAddress: blockAddress,
        acquireTransactionTag: Const(0),
        acquireIssued: Const(0),
        acquireCompleted: Const(0),
        releaseEnable: takeRelease,
        releaseIndex: selectedTag,
        issueEnable: request.accepted,
        issueIndex: request.data.tag,
        completeEnable: refill.accepted,
        completeIndex: refill.data.tag,
        lookupLineAddress: blockAddress,
        capacity: capacity,
        maximumMerges: maximumMerges);

    // Explicit matches also reject the unused encodings of a non-power-of-two
    // table, without indexing outside a bitmap in generated hardware.
    Logic matches(Logic bitmap, Logic tag) => [
          for (var i = 0; i < capacity; i++) bitmap[i] & tag.eq(i),
        ].rconcat().or();
    addOutput('completedTags', width: capacity) <= table.completedTags;
    addOutput('selectedValid') <= ~reset & matches(completedTags, selectedTag);
    takeRelease <= release & selectedValid;
    takeMiss <=
        acquire &
            ~reset &
            ~takeRelease &
            (table.lookupHit | ~pending | request.ready);
    addOutput('released') <= table.releaseReady;
    addOutput('reclaimed') <= table.reclaimed;
    addOutput('acquired') <= table.acquireReady;
    addOutput('acquiredTag', width: tagWidth) <= table.acquiredIndex;
    addOutput('merged') <= acquired & table.acquiredExisting;
    addOutput('pendingBlock') <= table.lookupHit;

    final launch = table.payloadWriteEnable;
    pending <= flop(clk, launch | (pending & ~request.ready), reset: reset);
    request.valid <= pending & ~reset;
    request.data.tag <=
        flop(clk, table.payloadWriteIndex, en: launch, reset: reset);
    request.data.data <= flop(clk, blockAddress, en: launch, reset: reset);
    final awaited =
        matches(table.issuedTags & ~table.completedTags, refill.data.tag);
    refill.ready <= ~reset & acceptRefill & awaited;
    addOutput('unexpectedRefill') <= ~reset & refill.valid & ~awaited;

    final lines = HeadMetadataCache(
      clk: clk,
      reset: reset,
      lookupIndex: selectedTag,
      writeEnable: refill.accepted,
      writeIndex: refill.data.tag,
      writeEntry: refill.data.data,
      entryCount: capacity,
      memoryConfiguration: memoryConfiguration,
    );
    selectedLine = addTypedPayloadOutput(this, 'selectedLine', refill.data.data)
      ..gets(lines.lookupEntry);
  }
}
