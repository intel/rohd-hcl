// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// speculation_tag_manager.dart
// Speculation identity allocation and dependency-mask tracking.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Allocates speculation identities and records active older contexts.
///
/// Each accepted [allocation] sets its tag in [activeMask] and returns the
/// active older tags as [SpeculationContext.dependencyMask]. An accepted
/// [release] clears its tag. A release accepted in the same cycle as an
/// allocation is excluded from the new dependency mask; if both operations
/// select the same tag, allocation wins and creates a new active owner.
///
/// The allocation stream is ready-and-valid rather than irrevocable because
/// releases may remove dependencies while a proposed tag is stalled.
/// {@category Flow Control}
class SpeculationTagManager extends Module {
  /// Number of independently tracked speculation contexts.
  final int capacity;

  /// Width of speculation tags.
  final int tagWidth;

  /// Stream allocating speculation contexts.
  late final ReadyValidInterface<SpeculationContext> allocation;

  /// Stream releasing speculation contexts.
  late final ReadyValidInterface<TagRelease> release;

  /// One bit per currently active speculation context.
  Logic get activeMask => output('activeMask');

  /// Number of identities currently available for allocation.
  Logic get availableCount => output('availableCount');

  /// High when no speculation identity is available.
  Logic get exhausted => output('exhausted');

  /// High when an accepted release tag is outside the configured capacity.
  Logic get invalidRelease => output('invalidRelease');

  /// High when an accepted release selects an inactive context.
  Logic get doubleRelease => output('doubleRelease');

  /// Creates a speculation tag and dependency-mask manager.
  SpeculationTagManager({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<SpeculationContext> allocation,
    required ReadyValidInterface<TagRelease> release,
    required this.capacity,
    IndexAllocationGenerator allocationGenerator =
        lowestFreeIndexAllocationGenerator,
    String allocationPolicyName = 'lowestFree',
    super.name = 'speculation_tag_manager',
  })  : tagWidth = allocation.data.tagWidth,
        super(
          definitionName: 'SpeculationTagManager_C${capacity}_'
              'P$allocationPolicyName',
        ) {
    if (capacity < 1 ||
        allocation.data.capacity != capacity ||
        release.data.tag.width != tagWidth) {
      throw ArgumentError(
          'Allocation and release must match the positive capacity.');
    }
    allocation.requireConsumerComposableWith(ReadyValidContract.readyAndValid,
        providerName: name);
    release.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.allocation = addPairInterface(allocation, PairRole.provider,
        uniquify: (original) => 'allocation_$original');
    this.release = addPairInterface(release, PairRole.consumer,
        uniquify: (original) => 'release_$original');
    addOutput('activeMask', width: capacity);
    addOutput('availableCount', width: max(1, (capacity + 1).log2Ceil));
    addOutput('exhausted');
    addOutput('invalidRelease');
    addOutput('doubleRelease');

    final indexAllocation = IrrevocableReadyValidInterface<Logic>(
        Logic(name: '${name}_allocated_tag', width: tagWidth));
    final indexRelease = ReadyAndValidInterface<TagRelease>(
        TagRelease(tagWidth: tagWidth, name: '${name}_index_release'));
    final indexPool = ReadyValidIndexPool(
        clk: localClk,
        reset: localReset,
        allocation: indexAllocation,
        release: indexRelease,
        capacity: capacity,
        allocationGenerator: allocationGenerator,
        allocationPolicyName: allocationPolicyName,
        name: '${name}_index_pool');
    indexAllocation.ready <= this.allocation.ready;
    this.allocation.valid <= indexAllocation.valid;
    this.allocation.data.tag <= indexAllocation.data;
    indexRelease.valid <= this.release.valid;
    indexRelease.data <= this.release.data;
    this.release.ready <= indexRelease.ready;

    this.allocation.data.dependencyMask <= indexPool.allocatedMaskAfterReleases;
    activeMask <= indexPool.allocatedMask;
    availableCount <= indexPool.availableCount;
    exhausted <= indexPool.exhausted;
    invalidRelease <= indexPool.invalidRelease;
    doubleRelease <= indexPool.doubleRelease;
  }
}
