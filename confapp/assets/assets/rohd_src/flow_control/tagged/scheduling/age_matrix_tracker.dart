// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// age_matrix_tracker.dart
// Non-compacting relative-age tracking.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Tracks relative age for a bounded non-compacting entry array.
///
/// Each accepted [allocation] identifies a newly youngest entry. Each accepted
/// [release] removes an entry. A same-index release and allocation atomically
/// replaces the old owner with a new youngest owner. Other simultaneous
/// allocation and release operations both take effect.
/// Duplicate allocations are diagnosed but make the entry youngest, unlike the
/// default [MultiAgeMatrixTracker] policy.
/// {@category Flow Control}
class AgeMatrixTracker extends Module {
  /// Number of tracked entries.
  final int entryCount;

  /// Width of an entry index.
  final int indexWidth;

  /// Stream identifying newly allocated entries.
  late final ReadyValidInterface<Logic> allocation;

  /// Stream identifying released entries.
  late final ReadyValidInterface<TagRelease> release;

  /// One valid bit per tracked entry.
  Logic get validEntries => output('validEntries');

  /// Row-major relative-age matrix.
  Logic get olderThan => output('olderThan');

  /// High for an accepted out-of-range allocation.
  Logic get invalidAllocation => output('invalidAllocation');

  /// High when allocation targets an entry not released in the same cycle.
  Logic get duplicateAllocation => output('duplicateAllocation');

  /// High for an accepted out-of-range release.
  Logic get invalidRelease => output('invalidRelease');

  /// High when release targets no live entry.
  Logic get doubleRelease => output('doubleRelease');

  /// Creates a non-compacting age matrix.
  AgeMatrixTracker({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Logic> allocation,
    required ReadyValidInterface<TagRelease> release,
    required this.entryCount,
    super.name = 'age_matrix_tracker',
  })  : indexWidth = allocation.data.width,
        super(
          definitionName:
              'AgeMatrixTracker_E${entryCount}_W${allocation.data.width}',
        ) {
    if (entryCount < 1) {
      throw ArgumentError.value(entryCount, 'entryCount', 'Must be positive.');
    }
    final minimumIndexWidth = max(1, entryCount.log2Ceil);
    if (indexWidth < minimumIndexWidth ||
        release.data.tag.width != indexWidth) {
      throw ArgumentError('Allocation and release indices must match and '
          'represent every entry.');
    }
    allocation.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    release.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.allocation = addPairInterface(allocation, PairRole.consumer,
        uniquify: (original) => 'allocation_$original');
    this.release = addPairInterface(release, PairRole.consumer,
        uniquify: (original) => 'release_$original');
    addOutput('validEntries', width: entryCount);
    addOutput('olderThan', width: entryCount * entryCount);
    addOutput('invalidAllocation');
    addOutput('duplicateAllocation');
    addOutput('invalidRelease');
    addOutput('doubleRelease');
    final capacityFillsIndexSpace = entryCount == (1 << indexWidth);
    final releaseInRange = capacityFillsIndexSpace
        ? Const(1)
        : this.release.data.tag.lt(Const(entryCount, width: indexWidth));
    final releaseMask = ReadyAndValidInterface(Logic(width: entryCount));
    releaseMask.valid <= this.release.valid;
    releaseMask.data <=
        [
          for (var index = 0; index < entryCount; index++)
            this.release.data.tag.eq(index),
        ].rconcat();
    this.release.ready <= releaseMask.ready;
    final tracker = MultiAgeMatrixTracker(
      clk: localClk,
      reset: localReset,
      allocations: [this.allocation],
      releaseMask: releaseMask,
      entryCount: entryCount,
      duplicateAllocationPolicy: DuplicateAgeAllocationPolicy.makeYoungest,
      name: '${name}_tracker',
    );
    validEntries <= tracker.validEntries;
    olderThan <= tracker.olderThan;
    invalidAllocation <= tracker.invalidAllocations;
    duplicateAllocation <= tracker.duplicateAllocations;
    invalidRelease <= this.release.accepted & ~releaseInRange;
    doubleRelease <= tracker.doubleReleaseMask.or();
  }
}
