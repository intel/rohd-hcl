// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_index_pool.dart
// Ready/valid allocation and release of free indices.
//
// 2026 August 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Allocates and releases indices through protocol-neutral ready/valid streams.
///
/// [allocation] offers the lowest available index and retains that offer while
/// stalled. [release] consumes every presented index; valid allocated indices
/// return to the pool, while invalid and duplicate releases are ignored and
/// reported. Reset restores every configured initially available index, or
/// every index otherwise.
///
/// This facade uses [ReadyValidMultiIndexPool] with one allocation and release
/// lane, retaining the scalar allocation-callback interpretation.
/// {@category Flow Control}
class ReadyValidIndexPool extends Module implements ReadyValidIndexAllocator {
  static String _definitionName(int capacity,
      List<int>? initiallyAvailableIndices, String allocationPolicyName) {
    final initiallyAvailable = initiallyAvailableIndices == null
        ? 'all'
        : initiallyAvailableIndices.join('_');
    return 'ReadyValidIndexPool_C${capacity}_I${initiallyAvailable}_'
        'P$allocationPolicyName';
  }

  /// Number of independently allocatable indices.
  @override
  final int capacity;

  /// Width required to represent every configured index.
  @override
  final int indexWidth;

  /// Stable identity of the configured allocation policy.
  final String allocationPolicyName;

  /// Irrevocable stream of allocated indices.
  @override
  late final IrrevocableReadyValidInterface<Logic> allocation;

  /// Stream returning previously allocated indices.
  @override
  late final ReadyValidInterface<TagRelease> release;

  /// Number of indices currently allocated.
  Logic get allocatedCount => output('allocatedCount');

  /// Registered ownership of every index.
  Logic get allocatedMask => output('allocatedMask');

  /// Ownership after accepted releases but before the current allocation.
  Logic get allocatedMaskAfterReleases => output('allocatedMaskAfterReleases');

  /// Number of indices not yet accepted from [allocation].
  @override
  Logic get availableCount => output('availableCount');

  /// High when no index can be allocated.
  @override
  Logic get exhausted => output('exhausted');

  /// High when a release index is outside the configured domain.
  Logic get invalidRelease => output('invalidRelease');

  /// High when a release names an index that is already available.
  Logic get doubleRelease => output('doubleRelease');

  /// Creates an index pool with lowest-index-first allocation.
  ReadyValidIndexPool(
      {required Logic clk,
      required Logic reset,
      required ReadyValidInterface<Logic> allocation,
      required ReadyValidInterface<TagRelease> release,
      required this.capacity,
      List<int>? initiallyAvailableIndices,
      IndexAllocationGenerator allocationGenerator =
          lowestFreeIndexAllocationGenerator,
      this.allocationPolicyName = 'lowestFree',
      super.name = 'ready_valid_index_pool'})
      : indexWidth = max(1, capacity.log2Ceil),
        super(
            definitionName: _definitionName(
                capacity, initiallyAvailableIndices, allocationPolicyName)) {
    if (capacity < 1) {
      throw ArgumentError.value(capacity, 'capacity', 'Must be positive.');
    }
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(allocationPolicyName)) {
      throw ArgumentError.value(allocationPolicyName, 'allocationPolicyName',
          'Must be a valid SystemVerilog identifier fragment.');
    }
    if (!identical(allocationGenerator, lowestFreeIndexAllocationGenerator) &&
        allocationPolicyName == 'lowestFree') {
      throw ArgumentError.value(allocationPolicyName, 'allocationPolicyName',
          'A custom allocation generator requires a distinct policy name.');
    }
    final initialAvailability = initiallyAvailableIndices ??
        List<int>.generate(capacity, (index) => index);
    if (initialAvailability.toSet().length != initialAvailability.length ||
        initialAvailability.any((index) => index < 0 || index >= capacity)) {
      throw ArgumentError.value(
          initiallyAvailableIndices,
          'initiallyAvailableIndices',
          'Must contain unique indices in the configured capacity.');
    }
    if (allocation.data.width != indexWidth ||
        release.data.tag.width != indexWidth) {
      throw ArgumentError(
          'Allocation and release index widths must both be $indexWidth.');
    }
    release.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    allocation.requireConsumerComposableWith(ReadyValidContract.irrevocable,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.allocation = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<Logic>(allocation.data.clone()),
      allocation,
      PairRole.provider,
      uniquify: (original) => 'allocation_$original',
    );
    this.release = addPairInterface(release, PairRole.consumer,
        uniquify: (original) => 'release_$original');
    final countWidth = max(1, (capacity + 1).log2Ceil);
    addOutput('allocatedCount', width: countWidth);
    addOutput('allocatedMask', width: capacity);
    addOutput('allocatedMaskAfterReleases', width: capacity);
    addOutput('availableCount', width: countWidth);
    addOutput('exhausted');
    addOutput('invalidRelease');
    addOutput('doubleRelease');

    final restore = ReadyAndValidInterface(Logic(width: capacity));
    restore.valid <= Const(0);
    restore.data <= Const(0, width: capacity);
    final pool = ReadyValidMultiIndexPool(
      clk: localClk,
      reset: localReset,
      quiesce: Const(0),
      allocations: [this.allocation],
      releases: [this.release],
      restore: restore,
      capacity: capacity,
      initiallyAvailableIndices: initiallyAvailableIndices,
      allocationGenerator: allocationGenerator,
      allocationPolicyName: allocationPolicyName,
      selectionMode: IndexAllocationSelectionMode.scalarCompatibility,
      name: '${name}_pool',
    );
    allocatedCount <= pool.allocatedCount;
    allocatedMask <= pool.allocatedMask;
    allocatedMaskAfterReleases <= pool.allocatedMasksAfterAllocationPrefixes[0];
    availableCount <= pool.availableCount;
    exhausted <= pool.exhausted;
    invalidRelease <= pool.invalidReleases;
    doubleRelease <= pool.doubleReleases;
  }
}
