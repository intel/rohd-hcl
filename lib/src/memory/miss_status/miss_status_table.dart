// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// miss_status_table.dart
// Miss-status lifecycle with replaceable synchronous metadata storage.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

SynchronousMemoryFunctor _selectMissStatusMemoryFunctor(
  MemoryConfiguration? configuration, {
  required int metadataWidth,
  required int addressWidth,
  required int capacity,
  required int readLatency,
  required SynchronousRamReadUnderWrite readUnderWrite,
}) {
  final request = SynchronousMemoryRequest(
    dataWidth: metadataWidth,
    addrWidth: addressWidth,
    entryCount: capacity,
    writePortCount: 1,
    readPortCount: 1,
    maskedWritePorts: const [false],
    readLatency: readLatency,
    readUnderWrite: readUnderWrite,
  );
  return resolveMemoryConfiguration(configuration).selectFunctor(request);
}

String _missStatusDefinitionName({
  required int capacity,
  required int maximumMerges,
  required int addressWidth,
  required int transactionTagWidth,
  required int metadataWidth,
  required int readLatency,
  required SynchronousRamReadUnderWrite readUnderWrite,
  required SynchronousMemoryFunctor memoryFunctor,
  required Logic payload,
}) =>
    'MissStatusTable_C${capacity}_M${maximumMerges}_'
    'A${addressWidth}_T${transactionTagWidth}_D${metadataWidth}_L$readLatency'
    '_U${readUnderWrite.name}_S${memoryFunctor.identity}_'
    '${payloadShapeIdentity(payload)}';

/// Stores miss payload metadata in a replaceable synchronous memory.
///
/// [MissStatusTableController] retains associative line ownership, reference
/// counts, transaction tags, and issue/completion state in flops. Only the
/// caller-defined metadata payload is placed behind the selected backing.
///
/// An enabled lookup produces [lookupResponseValid] after [readLatency] cycles.
/// [lookupHit], [lookupIndex], [lookupMergeCount], and [lookupState] are
/// aligned to that response. Acquire, release, issue, and completion
/// diagnostics remain immediate and retain
/// [CombinationalMissStatusTable]'s semantics.
/// {@category Tagged Architecture}
class MissStatusTable<MetadataType extends Logic> extends Module {
  /// Number of distinct cache-line misses.
  final int capacity;

  /// Maximum requests merged into one line miss.
  final int maximumMerges;

  /// Width of physical entry indices.
  final int indexWidth;

  /// Fixed lookup request-to-response latency.
  final int readLatency;

  /// Selected payload-memory implementation.
  late final SynchronousMemoryFunctor memoryFunctor;

  /// Required same-address read/write behavior.
  final SynchronousRamReadUnderWrite readUnderWrite;

  /// Resolved metadata payload-memory binding.
  late final SynchronousMemoryBinding memoryBinding;

  /// Stream acquiring or merging miss state.
  @protected
  late final ReadyValidInterface<MissStatusEntry<MetadataType>> acquire;

  /// Stream releasing one merged reference.
  @protected
  late final ReadyValidInterface<TagRelease> release;

  /// Stream marking an external request issued.
  @protected
  late final ReadyValidInterface<TagRelease> issue;

  /// Stream marking a response complete.
  @protected
  late final ReadyValidInterface<TagRelease> complete;

  /// State aligned with the current lookup response.
  late final MissStatusEntry<MetadataType> lookupState;

  /// High when a lookup response is present.
  Logic get lookupResponseValid => output('lookupResponseValid');

  /// High when the responding lookup matched an allocated line.
  Logic get lookupHit => output('lookupHit');

  /// Physical index selected by the responding lookup.
  Logic get lookupIndex => output('lookupIndex');

  /// Merge count selected by the responding lookup.
  Logic get lookupMergeCount => output('lookupMergeCount');

  /// Index acquired by the current accepted acquire.
  Logic get acquiredIndex => output('acquiredIndex');

  /// High when an accepted acquire merged an existing line.
  Logic get acquiredExisting => output('acquiredExisting');

  /// High when an accepted release reclaimed its entry.
  Logic get reclaimed => output('reclaimed');

  /// High when an acquire exceeded [maximumMerges].
  Logic get mergeOverflow => output('mergeOverflow');

  /// High when a release named no allocated entry.
  Logic get invalidRelease => output('invalidRelease');

  /// High when issue or completion named no allocated entry.
  Logic get invalidStateUpdate => output('invalidStateUpdate');

  /// High when acquire and release were offered together.
  Logic get operationConflict => output('operationConflict');

  /// Number of allocated distinct line misses.
  Logic get allocatedCount => output('allocatedCount');

  /// Allocation-valid sidecar bitmap, indexed by miss-status entry.
  Logic get allocatedTags => output('allocatedTags');

  /// Issued-state sidecar bitmap, indexed by miss-status entry.
  Logic get issuedTags => output('issuedTags');

  /// Completed-state sidecar bitmap, indexed by miss-status entry.
  Logic get completedTags => output('completedTags');

  /// High when no distinct line miss can be allocated.
  Logic get full => output('full');

  /// Creates a synchronous-payload miss-status table.
  MissStatusTable({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<MissStatusEntry<MetadataType>> acquire,
    required ReadyValidInterface<TagRelease> release,
    required ReadyValidInterface<TagRelease> issue,
    required ReadyValidInterface<TagRelease> complete,
    required Logic lookupEnable,
    required Logic lookupLineAddress,
    required this.capacity,
    required this.maximumMerges,
    this.readLatency = 1,
    SynchronousMemoryFunctor? memoryFunctor,
    MemoryConfiguration? memoryConfiguration,
    this.readUnderWrite = SynchronousRamReadUnderWrite.readFirst,
    super.name = 'miss_status_table',
  })  : indexWidth = max(1, capacity.log2Ceil),
        super(
          definitionName: _missStatusDefinitionName(
            capacity: capacity,
            maximumMerges: maximumMerges,
            addressWidth: lookupLineAddress.width,
            transactionTagWidth: acquire.data.transactionTagWidth,
            metadataWidth: acquire.data.metadata.width,
            readLatency: readLatency,
            readUnderWrite: readUnderWrite,
            memoryFunctor: memoryFunctor ??
                _selectMissStatusMemoryFunctor(
                  memoryConfiguration,
                  metadataWidth: acquire.data.metadata.width,
                  addressWidth: max(1, capacity.log2Ceil),
                  capacity: capacity,
                  readLatency: readLatency,
                  readUnderWrite: readUnderWrite,
                ),
            payload: acquire.data,
          ),
        ) {
    this.memoryFunctor = memoryFunctor ??
        _selectMissStatusMemoryFunctor(
          memoryConfiguration,
          metadataWidth: acquire.data.metadata.width,
          addressWidth: indexWidth,
          capacity: capacity,
          readLatency: readLatency,
          readUnderWrite: readUnderWrite,
        );
    if (capacity <= 0 || maximumMerges <= 0 || readLatency <= 0) {
      throw ArgumentError(
          'Capacity, maximumMerges, and readLatency must be positive.');
    }
    if (acquire.data.lineAddress.width != lookupLineAddress.width ||
        acquire.data.mergeCount.width != max(1, (maximumMerges + 1).log2Ceil) ||
        release.data.tag.width != indexWidth ||
        issue.data.tag.width != indexWidth ||
        complete.data.tag.width != indexWidth) {
      throw ArgumentError(
          'Line addresses and miss-status entry indices must match.');
    }
    for (final interface in [acquire, release, issue, complete]) {
      interface.requireProviderComposableWith(ReadyValidContract.readyAndValid,
          consumerName: name);
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localLookupEnable = addInput('lookupEnable', lookupEnable);
    final localLookupLineAddress = addInput(
        'lookupLineAddress', lookupLineAddress,
        width: lookupLineAddress.width);
    this.acquire = addPairInterface(acquire, PairRole.consumer,
        uniquify: (original) => 'acquire_$original');
    this.release = addPairInterface(release, PairRole.consumer,
        uniquify: (original) => 'release_$original');
    this.issue = addPairInterface(issue, PairRole.consumer,
        uniquify: (original) => 'issue_$original');
    this.complete = addPairInterface(complete, PairRole.consumer,
        uniquify: (original) => 'complete_$original');
    lookupState = addTypedPayloadOutput(this, 'lookupState', this.acquire.data);
    addOutput('lookupResponseValid');
    addOutput('lookupHit');
    addOutput('lookupIndex', width: indexWidth);
    addOutput('lookupMergeCount', width: max(1, (maximumMerges + 1).log2Ceil));
    addOutput('acquiredIndex', width: indexWidth);
    addOutput('acquiredExisting');
    addOutput('reclaimed');
    addOutput('mergeOverflow');
    addOutput('invalidRelease');
    addOutput('invalidStateUpdate');
    addOutput('operationConflict');
    addOutput('allocatedCount', width: max(1, (capacity + 1).log2Ceil));
    addOutput('allocatedTags', width: capacity);
    addOutput('issuedTags', width: capacity);
    addOutput('completedTags', width: capacity);
    addOutput('full');

    final controller = MissStatusTableController(
      clk: localClk,
      reset: localReset,
      acquireEnable: this.acquire.valid,
      acquireLineAddress: this.acquire.data.lineAddress,
      acquireTransactionTag: this.acquire.data.transactionTag,
      acquireIssued: this.acquire.data.issued,
      acquireCompleted: this.acquire.data.completed,
      releaseEnable: this.release.valid,
      releaseIndex: this.release.data.tag,
      issueEnable: this.issue.valid,
      issueIndex: this.issue.data.tag,
      completeEnable: this.complete.valid,
      completeIndex: this.complete.data.tag,
      lookupLineAddress: localLookupLineAddress,
      capacity: capacity,
      maximumMerges: maximumMerges,
      lineTableName: '${name}_line_table',
      name: '${name}_controller',
    );
    this.acquire.ready <= controller.acquireReady;
    this.release.ready <= controller.releaseReady;
    this.issue.ready <= Const(1);
    this.complete.ready <= Const(1);

    final memoryWrite =
        DataPortInterface(this.acquire.data.metadata.width, indexWidth);
    final memoryRead = SynchronousReadDataPortInterface(
        this.acquire.data.metadata.width, indexWidth);
    memoryWrite.en <= controller.payloadWriteEnable;
    memoryWrite.addr <= controller.payloadWriteIndex;
    memoryWrite.data <= this.acquire.data.metadata;
    memoryRead.en <= localLookupEnable;
    memoryRead.addr <= controller.lookupIndex;

    Logic delayed(Logic signal, String signalName) {
      var result = signal;
      for (var stage = 0; stage < readLatency; stage++) {
        result = flop(localClk, result, reset: localReset)
            .named('${name}_${signalName}_stage_$stage');
      }
      return result;
    }

    final delayedHit = delayed(controller.lookupHit, 'lookup_hit');
    final delayedIndex = delayed(controller.lookupIndex, 'lookup_index');
    final delayedMergeCount =
        delayed(controller.lookupMergeCount, 'lookup_merge_count');
    final delayedTransactionTag =
        delayed(controller.lookupTransactionTag, 'lookup_transaction_tag');
    final delayedIssued = delayed(controller.lookupIssued, 'lookup_issued');
    final delayedCompleted =
        delayed(controller.lookupCompleted, 'lookup_completed');
    final delayedLineAddress =
        delayed(localLookupLineAddress, 'lookup_line_address');
    final responseHit = memoryRead.valid & delayedHit;

    lookupResponseValid <= memoryRead.valid;
    lookupHit <= responseHit;
    lookupIndex <= mux(responseHit, delayedIndex, Const(0, width: indexWidth));
    lookupMergeCount <=
        mux(responseHit, delayedMergeCount,
            Const(0, width: delayedMergeCount.width));
    lookupState.metadata <=
        mux(responseHit, memoryRead.data,
            Const(0, width: this.acquire.data.metadata.width));
    lookupState.lineAddress <= delayedLineAddress;
    lookupState.transactionTag <=
        mux(
          responseHit,
          delayedTransactionTag,
          Const(0, width: delayedTransactionTag.width),
        );
    lookupState.mergeCount <=
        mux(
          responseHit,
          delayedMergeCount,
          Const(0, width: delayedMergeCount.width),
        );
    lookupState.issued <= responseHit & delayedIssued;
    lookupState.completed <= responseHit & delayedCompleted;
    acquiredIndex <= controller.acquiredIndex;
    acquiredExisting <= controller.acquiredExisting;
    reclaimed <= controller.reclaimed;
    mergeOverflow <= controller.mergeOverflow;
    invalidRelease <= controller.invalidRelease;
    invalidStateUpdate <= controller.invalidStateUpdate;
    operationConflict <= controller.operationConflict;
    allocatedCount <= controller.allocatedCount;
    allocatedTags <= controller.allocatedTags;
    issuedTags <= controller.issuedTags;
    completedTags <= controller.completedTags;
    full <= controller.full;

    memoryBinding = this.memoryFunctor(
      clk: localClk,
      reset: localReset,
      writePorts: [memoryWrite],
      readPorts: [memoryRead],
      entryCount: capacity,
      readLatency: readLatency,
      readUnderWrite: readUnderWrite,
      name: '${name}_metadata',
    );
  }
}
