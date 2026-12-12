// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// index_allocator.dart
// Common ready/valid free-index allocation contract and policies.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Elaborates a one-hot free-index allocation grant.
///
/// [available] has one bit per managed index. Stateful policies must advance
/// only when [accepted] is high, preserving their choice while an allocation
/// offer stalls.
typedef IndexAllocationGenerator = List<Logic> Function(
    {required List<Logic> available,
    required Logic accepted,
    required Logic clk,
    required Logic reset,
    required String name});

/// Creates a lowest-index-first allocation grant.
List<Logic> lowestFreeIndexAllocationGenerator(
    {required List<Logic> available,
    required Logic accepted,
    required Logic clk,
    required Logic reset,
    required String name}) {
  final grants =
      List.generate(available.length, (index) => Logic(name: '${name}_$index'));
  Combinational([
    CaseZ(available.rconcat(), conditionalType: ConditionalType.priority, [
      for (var index = 0; index < available.length; index++)
        CaseItem(
            Const(LogicValue.filled(available.length, LogicValue.z)
                .withSet(index, LogicValue.one)),
            [
              for (var grantIndex = 0;
                  grantIndex < available.length;
                  grantIndex++)
                grants[grantIndex] < (grantIndex == index ? 1 : 0)
            ])
    ], defaultItem: [
      for (final grant in grants) grant < 0
    ])
  ]);
  return grants;
}

/// Common contract implemented by multi-lane free-index allocators.
///
/// Allocation lanes make independent irrevocable offers. Release lanes are
/// ordered from lowest to highest lane so duplicate same-cycle returns have a
/// deterministic owner.
abstract interface class MultiIndexAllocator {
  /// Number of independently managed indices.
  int get capacity;

  /// Width required to represent every managed index.
  int get indexWidth;

  /// Number of independent allocation lanes.
  int get allocationLaneCount;

  /// Number of ordered release lanes.
  int get releaseLaneCount;

  /// Independent irrevocable streams offering free indices.
  List<IrrevocableReadyValidInterface<Logic>> get allocations;

  /// Ordered streams returning previously allocated indices.
  List<ReadyValidInterface<TagRelease>> get releases;

  /// One bit per currently allocated index.
  Logic get allocatedMask;

  /// Number of currently allocated indices.
  Logic get allocatedCount;

  /// Number of indices not yet accepted from an allocation lane.
  Logic get availableCount;

  /// High when every index is allocated.
  Logic get exhausted;
}

/// Multi-lane allocator with quiesced snapshot replacement and diagnostics.
///
/// This contract lets clients choose flat, banked, or future memory-backed
/// ownership implementations without changing recovery composition.
abstract interface class RestorableMultiIndexAllocator
    implements MultiIndexAllocator, StateTransactionCapabilityProvider {
  @override
  StateTransactionCapabilities get stateTransactionCapabilities;

  /// Snapshot transaction replacing the complete allocated-index bitmap.
  ReadyValidInterface<Logic> get restore;

  /// Ownership after releases and each accepted allocation-lane prefix.
  List<Logic> get allocatedMasksAfterAllocationPrefixes;

  /// High when fresh allocation is blocked and no retained offer remains.
  Logic get quiesced;

  /// One bit per allocation lane retaining a stalled offer.
  Logic get retainedAllocationLanes;

  /// One bit per accepted release outside the configured domain.
  Logic get invalidReleases;

  /// One bit per accepted release of an already available index.
  Logic get doubleReleases;

  /// One malformed allocation-policy indication per allocation lane.
  Logic get invalidAllocationSelections;
}

/// Builds one restorable multi-lane index allocator implementation.
typedef RestorableMultiIndexAllocatorBuilder = RestorableMultiIndexAllocator
    Function({
  required Logic clk,
  required Logic reset,
  required Logic quiesce,
  required List<ReadyValidInterface<Logic>> allocations,
  required List<ReadyValidInterface<TagRelease>> releases,
  required ReadyValidInterface<Logic> restore,
  required int capacity,
  required List<int>? initiallyAvailableIndices,
  required String name,
});

/// Late-bound restorable multi-index allocator implementation.
///
/// [identity] becomes part of a containing module's generated definition name,
/// preventing flat, banked, and future prefetched implementations from sharing
/// one structurally ambiguous definition.
class RestorableMultiIndexAllocatorFunctor {
  final RestorableMultiIndexAllocatorBuilder _build;

  /// Stable SystemVerilog-safe implementation identity.
  final String identity;

  /// Creates a named allocator implementation functor.
  const RestorableMultiIndexAllocatorFunctor(this.identity, this._build);

  /// Instantiates the selected allocator implementation.
  RestorableMultiIndexAllocator call(
          {required Logic clk,
          required Logic reset,
          required Logic quiesce,
          required List<ReadyValidInterface<Logic>> allocations,
          required List<ReadyValidInterface<TagRelease>> releases,
          required ReadyValidInterface<Logic> restore,
          required int capacity,
          required List<int>? initiallyAvailableIndices,
          required String name}) =>
      _build(
          clk: clk,
          reset: reset,
          quiesce: quiesce,
          allocations: allocations,
          releases: releases,
          restore: restore,
          capacity: capacity,
          initiallyAvailableIndices: initiallyAvailableIndices,
          name: name);
}
