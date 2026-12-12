// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// combinational_miss_status_table.dart
// Associative cache-line miss merging and lifecycle state.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

String _missStatusDefinitionName(int capacity, int maximumMerges,
        int addressWidth, int tagWidth, int metadataWidth, Logic payload) =>
    'MissStatusTable_C${capacity}_M${maximumMerges}_'
    'A${addressWidth}_T${tagWidth}_D${metadataWidth}_'
    '${payloadShapeIdentity(payload)}';

/// Associates cache-line misses with transaction tags and merge state.
///
/// [acquire] merges an equal line address or allocates a new entry through
/// [ReferenceCountedAssociativeTable]. [release] removes one merged reference
/// and reclaims the entry after its final reference. Separate [issue] and
/// [complete] streams preserve external-request and response state instead of
/// collapsing them into one valid bit. The table owns
/// [MissStatusEntry.mergeCount]; its acquire value is ignored.
///
/// Replay storage remains an explicit composition with
/// [ReadyValidTaggedReplayBuffer], allowing callers to choose replay payload,
/// backoff, cancellation, and scheduling policy independently.
///
/// This implementation places caller metadata in flops for combinational
/// lookup. [MissStatusTableController] owns the shared associative allocation
/// and lifecycle behavior. Use [MissStatusTable] when caller
/// metadata should bind through a [SynchronousMemoryFunctor].
/// {@category Tagged Architecture}
class CombinationalMissStatusTable<MetadataType extends Logic> extends Module {
  /// Number of distinct cache-line misses.
  final int capacity;

  /// Maximum number of requests merged into one line miss.
  final int maximumMerges;

  /// Width of table entry indices.
  final int indexWidth;

  /// Stream acquiring or merging miss state.
  @protected
  late final ReadyValidInterface<MissStatusEntry<MetadataType>> acquire;

  /// Stream releasing one request reference from an entry.
  @protected
  late final ReadyValidInterface<TagRelease> release;

  /// Stream marking an entry's external request issued.
  @protected
  late final ReadyValidInterface<TagRelease> issue;

  /// Stream marking an entry's response complete.
  @protected
  late final ReadyValidInterface<TagRelease> complete;

  /// State selected by the combinational line-address lookup.
  ///
  /// Payload fields are zero when [lookupHit] is low.
  late final MissStatusEntry<MetadataType> lookupState;

  /// High when the lookup line has an allocated entry.
  Logic get lookupHit => output('lookupHit');

  /// Index selected by the lookup line.
  Logic get lookupIndex => output('lookupIndex');

  /// Number of merged references for the lookup line.
  Logic get lookupMergeCount => output('lookupMergeCount');

  /// Index acquired by the current accepted request.
  Logic get acquiredIndex => output('acquiredIndex');

  /// High when the accepted acquire merged an existing entry.
  Logic get acquiredExisting => output('acquiredExisting');

  /// High when an accepted release reclaimed its entry.
  Logic get reclaimed => output('reclaimed');

  /// High when an acquire exceeds [maximumMerges].
  Logic get mergeOverflow => output('mergeOverflow');

  /// High for an invalid release.
  Logic get invalidRelease => output('invalidRelease');

  /// High for an issue or completion targeting no allocated entry.
  Logic get invalidStateUpdate => output('invalidStateUpdate');

  /// High when acquire and release are offered together.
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

  /// Creates an associative miss-status table.
  CombinationalMissStatusTable({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<MissStatusEntry<MetadataType>> acquire,
    required ReadyValidInterface<TagRelease> release,
    required ReadyValidInterface<TagRelease> issue,
    required ReadyValidInterface<TagRelease> complete,
    required Logic lookupLineAddress,
    required this.capacity,
    required this.maximumMerges,
    super.name = 'combinational_miss_status_table',
  })  : indexWidth = max(1, capacity.log2Ceil),
        super(
          definitionName: _missStatusDefinitionName(
              capacity,
              maximumMerges,
              lookupLineAddress.width,
              acquire.data.transactionTagWidth,
              acquire.data.metadata.width,
              acquire.data),
        ) {
    if (capacity < 1 || maximumMerges < 1) {
      throw ArgumentError('Capacity and maximumMerges must be positive.');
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
        name: '${name}_controller');
    this.acquire.ready <= controller.acquireReady;
    this.release.ready <= controller.releaseReady;
    this.issue.ready <= Const(1);
    this.complete.ready <= Const(1);

    final metadata = [
      for (var index = 0; index < capacity; index++)
        this.acquire.data.metadata.cloneTyped(name: '${name}_metadata_$index')
    ];
    Logic selectedMetadata = metadata.last;
    for (var index = capacity - 2; index >= 0; index--) {
      selectedMetadata = mux(
          controller.lookupIndex.eq(index), metadata[index], selectedMetadata);
    }
    lookupHit <= controller.lookupHit;
    lookupIndex <= controller.lookupIndex;
    lookupMergeCount <= controller.lookupMergeCount;
    lookupState.metadata <=
        mux(controller.lookupHit, selectedMetadata,
            Const(0, width: this.acquire.data.metadata.width));
    lookupState.lineAddress <= localLookupLineAddress;
    lookupState.transactionTag <= controller.lookupTransactionTag;
    lookupState.mergeCount <= controller.lookupMergeCount;
    lookupState.issued <= controller.lookupIssued;
    lookupState.completed <= controller.lookupCompleted;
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

    Sequential(localClk, reset: localReset, resetValues: {
      for (final entry in metadata) entry: 0,
    }, [
      for (var index = 0; index < capacity; index++)
        If(
            controller.payloadWriteEnable &
                controller.payloadWriteIndex.eq(index),
            then: [
              metadata[index] < this.acquire.data.metadata,
            ]),
    ]);
  }
}
