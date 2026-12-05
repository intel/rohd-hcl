// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// miss_status_table_controller.dart
// Associative ownership and lifecycle controller for miss-status tables.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Controls miss merging, ownership, and lifecycle independently of payload.
///
/// Caller-defined metadata is intentionally absent. [payloadWriteEnable] and
/// [payloadWriteIndex] identify a newly allocated miss whose payload must be
/// committed by the containing table. Transaction ownership, issue/completion
/// state, validity, reference counts, and associative line lookup remain
/// highly ported flop state.
/// {@category Tagged Architecture}
class MissStatusTableController extends Module {
  /// Number of distinct cache-line misses.
  final int capacity;

  /// Maximum number of requests merged into one miss.
  final int maximumMerges;

  /// Width of physical entry indices.
  final int indexWidth;

  /// High when the acquire request is accepted.
  Logic get acquireReady => output('acquireReady');

  /// High when the release request is accepted.
  Logic get releaseReady => output('releaseReady');

  /// High when a lookup line is allocated.
  Logic get lookupHit => output('lookupHit');

  /// Physical index selected by lookup.
  Logic get lookupIndex => output('lookupIndex');

  /// Number of requests merged into the lookup line.
  Logic get lookupMergeCount => output('lookupMergeCount');

  /// Transaction tag retained by the lookup line.
  Logic get lookupTransactionTag => output('lookupTransactionTag');

  /// Whether the lookup line's external request has issued.
  Logic get lookupIssued => output('lookupIssued');

  /// Whether the lookup line's response has completed.
  Logic get lookupCompleted => output('lookupCompleted');

  /// High when a newly allocated entry requires a payload write.
  Logic get payloadWriteEnable => output('payloadWriteEnable');

  /// Physical destination for a newly allocated payload.
  Logic get payloadWriteIndex => output('payloadWriteIndex');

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

  /// Creates a miss-status ownership and lifecycle controller.
  MissStatusTableController({
    required Logic clk,
    required Logic reset,
    required Logic acquireEnable,
    required Logic acquireLineAddress,
    required Logic acquireTransactionTag,
    required Logic acquireIssued,
    required Logic acquireCompleted,
    required Logic releaseEnable,
    required Logic releaseIndex,
    required Logic issueEnable,
    required Logic issueIndex,
    required Logic completeEnable,
    required Logic completeIndex,
    required Logic lookupLineAddress,
    required this.capacity,
    required this.maximumMerges,
    String? lineTableName,
    super.name = 'miss_status_table_controller',
  })  : indexWidth = max(1, capacity.log2Ceil),
        super(
          definitionName: 'MissStatusTableController_'
              'C${capacity}_M${maximumMerges}_'
              'A${acquireLineAddress.width}_T${acquireTransactionTag.width}',
        ) {
    if (capacity <= 0 || maximumMerges <= 0) {
      throw ArgumentError('Capacity and maximumMerges must be positive.');
    }
    if (lookupLineAddress.width != acquireLineAddress.width ||
        releaseIndex.width != indexWidth ||
        issueIndex.width != indexWidth ||
        completeIndex.width != indexWidth) {
      throw ArgumentError(
          'Line addresses and miss-status entry indices must match.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localAcquireEnable = addInput('acquireEnable', acquireEnable);
    final localAcquireLineAddress = addInput(
        'acquireLineAddress', acquireLineAddress,
        width: acquireLineAddress.width);
    final localAcquireTransactionTag = addInput(
        'acquireTransactionTag', acquireTransactionTag,
        width: acquireTransactionTag.width);
    final localAcquireIssued = addInput('acquireIssued', acquireIssued);
    final localAcquireCompleted =
        addInput('acquireCompleted', acquireCompleted);
    final localReleaseEnable = addInput('releaseEnable', releaseEnable);
    final localReleaseIndex =
        addInput('releaseIndex', releaseIndex, width: indexWidth);
    final localIssueEnable = addInput('issueEnable', issueEnable);
    final localIssueIndex =
        addInput('issueIndex', issueIndex, width: indexWidth);
    final localCompleteEnable = addInput('completeEnable', completeEnable);
    final localCompleteIndex =
        addInput('completeIndex', completeIndex, width: indexWidth);
    final localLookupLineAddress = addInput(
        'lookupLineAddress', lookupLineAddress,
        width: lookupLineAddress.width);

    addOutput('acquireReady');
    addOutput('releaseReady');
    addOutput('lookupHit');
    addOutput('lookupIndex', width: indexWidth);
    addOutput('lookupMergeCount', width: max(1, (maximumMerges + 1).log2Ceil));
    addOutput('lookupTransactionTag', width: acquireTransactionTag.width);
    addOutput('lookupIssued');
    addOutput('lookupCompleted');
    addOutput('payloadWriteEnable');
    addOutput('payloadWriteIndex', width: indexWidth);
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

    final table = ReferenceCountedAssociativeTable(
      clk: localClk,
      reset: localReset,
      acquireEnable: localAcquireEnable,
      acquireTag: localAcquireLineAddress,
      releaseEnable: localReleaseEnable,
      releaseIndex: localReleaseIndex,
      lookupTag: localLookupLineAddress,
      capacity: capacity,
      maximumReferences: maximumMerges,
      name: lineTableName ?? '${name}_line_table',
    );
    final entryValid = [
      for (var index = 0; index < capacity; index++)
        Logic(name: '${name}_entry_valid_$index')
    ];
    final transactionTags = [
      for (var index = 0; index < capacity; index++)
        Logic(
            name: '${name}_transaction_tag_$index',
            width: acquireTransactionTag.width)
    ];
    final issued = [
      for (var index = 0; index < capacity; index++)
        Logic(name: '${name}_issued_$index')
    ];
    final completed = [
      for (var index = 0; index < capacity; index++)
        Logic(name: '${name}_completed_$index')
    ];
    final acquireNew = (table.acquireAccepted & ~table.acquireExisting)
        .named('${name}_acquire_new');
    allocatedTags <= entryValid.rconcat();
    issuedTags <= issued.rconcat();
    completedTags <= completed.rconcat();
    final capacityFillsIndexSpace = capacity == (1 << indexWidth);
    Logic inRange(Logic index, String operation) => capacityFillsIndexSpace
        ? Const(1)
        : index
            .lt(Const(capacity, width: indexWidth))
            .named('${name}_${operation}_in_range');
    final issueInRange = inRange(localIssueIndex, 'issue');
    final completeInRange = inRange(localCompleteIndex, 'complete');
    var issueWasValid = entryValid.last;
    var completeWasValid = entryValid.last;
    var selectedTransactionTag = transactionTags.last;
    var selectedIssued = issued.last;
    var selectedCompleted = completed.last;
    for (var index = capacity - 2; index >= 0; index--) {
      issueWasValid =
          mux(localIssueIndex.eq(index), entryValid[index], issueWasValid);
      completeWasValid = mux(
          localCompleteIndex.eq(index), entryValid[index], completeWasValid);
      selectedTransactionTag = mux(table.lookupIndex.eq(index),
          transactionTags[index], selectedTransactionTag);
      selectedIssued =
          mux(table.lookupIndex.eq(index), issued[index], selectedIssued);
      selectedCompleted =
          mux(table.lookupIndex.eq(index), completed[index], selectedCompleted);
    }
    final acceptedIssue = (localIssueEnable & issueInRange & issueWasValid)
        .named('${name}_issue');
    final acceptedComplete =
        (localCompleteEnable & completeInRange & completeWasValid)
            .named('${name}_complete');

    acquireReady <= table.acquireAccepted;
    releaseReady <= table.releaseAccepted;
    lookupHit <= table.lookupHit;
    lookupIndex <= table.lookupIndex;
    lookupMergeCount <= table.lookupReferenceCount;
    lookupTransactionTag <=
        mux(
          table.lookupHit,
          selectedTransactionTag,
          Const(0, width: selectedTransactionTag.width),
        );
    lookupIssued <= table.lookupHit & selectedIssued;
    lookupCompleted <= table.lookupHit & selectedCompleted;
    payloadWriteEnable <= acquireNew;
    payloadWriteIndex <= table.acquireIndex;
    acquiredIndex <= table.acquireIndex;
    acquiredExisting <= table.acquireExisting;
    reclaimed <= table.reclaimed;
    mergeOverflow <= table.referenceOverflow;
    invalidRelease <= table.invalidRelease;
    invalidStateUpdate <=
        (localIssueEnable & (~issueInRange | ~issueWasValid)) |
            (localCompleteEnable & (~completeInRange | ~completeWasValid));
    operationConflict <= table.operationConflict;
    allocatedCount <= table.allocatedCount;
    full <= table.full;

    Sequential(localClk, reset: localReset, resetValues: {
      for (final entry in entryValid) entry: 0,
      for (final entry in transactionTags) entry: 0,
      for (final entry in issued) entry: 0,
      for (final entry in completed) entry: 0,
    }, [
      for (var index = 0; index < capacity; index++) ...[
        If(acquireNew & table.acquireIndex.eq(index), then: [
          entryValid[index] < 1,
          transactionTags[index] < localAcquireTransactionTag,
          issued[index] < localAcquireIssued,
          completed[index] < localAcquireCompleted,
        ]),
        If(acceptedIssue & localIssueIndex.eq(index), then: [
          issued[index] < 1,
        ]),
        If(acceptedComplete & localCompleteIndex.eq(index), then: [
          completed[index] < 1,
        ]),
        If(table.reclaimed & localReleaseIndex.eq(index), then: [
          entryValid[index] < 0,
          issued[index] < 0,
          completed[index] < 0,
        ]),
      ],
    ]);
  }
}
