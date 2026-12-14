// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// banked_index_pool_core_test.dart
// Tests direct and ready/valid banked index allocation actions.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

/// Five indices in two interleaved banks: bank zero owns 0, 2, and 4, and
/// bank one owns 1 and 3.
class _PoolHarness extends Module {
  static const _capacity = 5;
  static const _lanes = 2;

  late final Module pool;

  /// The core, which is beneath the shell once the harness is built.
  BankedIndexPool get core => switch (pool) {
        final BankedIndexPool core => core,
        _ => pool.subModules.whereType<BankedIndexPool>().single,
      };

  _PoolHarness(
      {required bool readyValid,
      List<int>? initiallyAvailableIndices,
      RestorableMultiIndexAllocatorFunctor? bankImplementation}) {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final quiesce = addInput('quiesce', Logic());
    final allocate = [
      for (var lane = 0; lane < _lanes; lane++)
        addInput('allocate$lane', Logic())
    ];
    final release = [
      for (var lane = 0; lane < _lanes; lane++)
        addInput('release$lane', Logic())
    ];
    final releaseIndices = [
      for (var lane = 0; lane < _lanes; lane++)
        addInput('releaseIndex$lane', Logic(width: 3), width: 3)
    ];
    final restore = addInput('restore', Logic());
    final restoreMask =
        addInput('restoreMask', Logic(width: _capacity), width: _capacity);

    final List<Logic> allocationValid;
    final List<Logic> allocationIndices;
    final List<Logic> canRelease;
    final Logic canRestore;
    final List<Logic> prefixes;
    final List<Logic> bankAvailableCounts;
    if (readyValid) {
      final allocations = [
        for (final ready in allocate)
          ReadyAndValidInterface(Logic(width: 3))..ready.gets(ready)
      ];
      final releases = [
        for (var lane = 0; lane < _lanes; lane++)
          ReadyAndValidInterface(TagRelease(tagWidth: 3))
            ..valid.gets(release[lane])
            ..data.tag.gets(releaseIndices[lane])
      ];
      final restoreChannel = ReadyAndValidInterface(Logic(width: _capacity))
        ..valid.gets(restore)
        ..data.gets(restoreMask);
      final shell = ReadyValidBankedIndexPool(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        allocations: allocations,
        releases: releases,
        restore: restoreChannel,
        capacity: _capacity,
        initiallyAvailableIndices: initiallyAvailableIndices,
        bankImplementation: bankImplementation,
      );
      pool = shell;
      allocationValid = [for (final lane in allocations) lane.valid];
      allocationIndices = [for (final lane in allocations) lane.data];
      canRelease = [for (final lane in releases) lane.ready];
      canRestore = restoreChannel.ready;
      prefixes = shell.allocatedMasksAfterAllocationPrefixes;
      bankAvailableCounts = shell.bankAvailableCounts;
    } else {
      final core = BankedIndexPool(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        allocate: allocate,
        release: release,
        releaseIndices: releaseIndices,
        restore: restore,
        restoreMask: restoreMask,
        capacity: _capacity,
        initiallyAvailableIndices: initiallyAvailableIndices,
        bankImplementation: bankImplementation,
      );
      pool = core;
      allocationValid = core.allocationValid;
      allocationIndices = core.allocationIndices;
      canRelease = core.canRelease;
      canRestore = core.canRestore;
      prefixes = core.allocatedMasksAfterAllocationPrefixes;
      bankAvailableCounts = core.bankAvailableCounts;
    }

    for (var lane = 0; lane < _lanes; lane++) {
      addOutput('valid$lane') <= allocationValid[lane];
      addOutput('index$lane', width: 3) <= allocationIndices[lane];
      addOutput('canRelease$lane') <= canRelease[lane];
      addOutput('bankAvailableCount$lane',
              width: bankAvailableCounts[lane].width) <=
          bankAvailableCounts[lane];
    }
    addOutput('canRestore') <= canRestore;
    for (var prefix = 0; prefix < prefixes.length; prefix++) {
      addOutput('prefix$prefix', width: _capacity) <= prefixes[prefix];
    }
    for (final name in [
      'allocatedMask',
      'allocatedCount',
      'availableCount',
      'exhausted',
      'quiesced',
      'retainedAllocationLanes',
      'invalidReleases',
      'doubleReleases',
      'invalidAllocationSelections',
      'bankExhausted',
    ]) {
      final status = pool.output(name);
      addOutput(name, width: status.width) <= status;
    }
  }
}

const _idle = {
  'clk': 0,
  'reset': 1,
  'quiesce': 0,
  'allocate0': 0,
  'allocate1': 0,
  'release0': 0,
  'release1': 0,
  'releaseIndex0': 0,
  'releaseIndex1': 0,
  'restore': 0,
  'restoreMask': 0,
};

void main() {
  tearDown(Simulator.reset);

  final vectors = [
    Vector(_idle, {}),
    Vector({'clk': 1}, {'allocatedMask': 0, 'retainedAllocationLanes': 0}),

    // Each bank offers its own lowest index; lane zero stalls and keeps its
    // offer while lane one drains bank one.
    Vector({
      'clk': 0,
      'reset': 0,
      'allocate1': 1
    }, {
      'valid0': 1,
      'index0': 0,
      'valid1': 1,
      'index1': 1,
      'prefix0': 0,
      'prefix1': 0,
      'prefix2': 2,
      'canRelease0': 1,
      'canRelease1': 1,
      'invalidAllocationSelections': 0,
    }),
    Vector({
      'clk': 1
    }, {
      'allocatedMask': 2,
      'allocatedCount': 1,
      'availableCount': 4,
      'retainedAllocationLanes': 1,
    }),
    Vector({'clk': 0}, {'valid0': 1, 'index0': 0, 'valid1': 1, 'index1': 3}),
    Vector({
      'clk': 1
    }, {
      'allocatedMask': 10,
      'bankExhausted': 2,
      'bankAvailableCount0': 3,
      'bankAvailableCount1': 0,
      'exhausted': 0,
    }),

    // Bank one is exhausted, so lane one has no offer and its allocate is
    // ignored although bank zero still holds free indices.
    Vector({'clk': 0}, {'valid0': 1, 'index0': 0, 'valid1': 0, 'prefix2': 10}),
    Vector({'clk': 1}, {'allocatedMask': 10, 'allocatedCount': 2}),
    Vector({'clk': 0, 'allocate0': 1, 'allocate1': 0},
        {'valid0': 1, 'index0': 0, 'prefix1': 11}),
    Vector({'clk': 1}, {'allocatedMask': 11}),
    Vector({'clk': 0}, {'valid0': 1, 'index0': 2}),
    Vector({'clk': 1}, {'allocatedMask': 15}),
    Vector({'clk': 0}, {'valid0': 1, 'index0': 4}),
    Vector({
      'clk': 1
    }, {
      'allocatedMask': 31,
      'allocatedCount': 5,
      'availableCount': 0,
      'exhausted': 1,
      'bankExhausted': 3,
      'retainedAllocationLanes': 0,
      'valid0': 0,
      'valid1': 0,
    }),

    // Release lane zero precedes its duplicate on lane one, and an index
    // released and taken on one edge stays allocated.
    Vector({
      'clk': 0,
      'release0': 1,
      'releaseIndex0': 2,
      'release1': 1,
      'releaseIndex1': 2,
    }, {
      'doubleReleases': 2,
      'invalidReleases': 0,
      'prefix0': 27,
      'valid0': 1,
      'index0': 2,
      'valid1': 0,
      'prefix1': 31,
      'prefix2': 31,
    }),
    Vector({'clk': 1}, {'allocatedMask': 31, 'allocatedCount': 5}),

    // An out-of-range release is taken, reported, and dropped; a release
    // into bank one funds a fresh offer on lane one alone.
    Vector({
      'clk': 0,
      'allocate0': 0,
      'releaseIndex0': 7,
      'releaseIndex1': 3,
    }, {
      'canRelease0': 1,
      'invalidReleases': 1,
      'doubleReleases': 0,
      'prefix0': 23,
      'valid0': 0,
      'valid1': 1,
      'index1': 3,
    }),
    Vector({
      'clk': 1
    }, {
      'allocatedMask': 23,
      'allocatedCount': 4,
      'retainedAllocationLanes': 2,
    }),

    // Two releases enter bank zero on one edge.
    Vector({
      'clk': 0,
      'releaseIndex0': 0,
      'releaseIndex1': 4,
    }, {
      'invalidReleases': 0,
      'doubleReleases': 0,
      'prefix0': 6,
      'valid0': 1,
      'index0': 0,
    }),
    Vector({
      'clk': 1
    }, {
      'allocatedMask': 6,
      'allocatedCount': 2,
      'availableCount': 3,
      'bankAvailableCount0': 2,
      'bankAvailableCount1': 1,
      'retainedAllocationLanes': 3,
    }),

    // A restore offered before the pool is quiesced is ignored.
    Vector({
      'clk': 0,
      'release0': 0,
      'release1': 0,
      'restore': 1,
      'restoreMask': 17,
    }, {
      'canRestore': 0,
      'quiesced': 0
    }),
    Vector({'clk': 1}, {'allocatedMask': 6}),

    // Bank zero quiesces first, but the restore waits for every bank, so
    // bank zero does not take its rows of the snapshot alone.
    Vector({'clk': 0, 'quiesce': 1, 'allocate0': 1},
        {'valid0': 1, 'index0': 0, 'quiesced': 0, 'canRestore': 0}),
    Vector({'clk': 1}, {'allocatedMask': 7, 'retainedAllocationLanes': 2}),
    Vector({'clk': 0, 'allocate0': 0, 'allocate1': 1},
        {'valid0': 0, 'valid1': 1, 'index1': 3, 'canRestore': 0}),
    Vector({
      'clk': 1
    }, {
      'allocatedMask': 15,
      'retainedAllocationLanes': 0,
      'quiesced': 1,
      'canRestore': 1,
    }),

    // A release offered into bank one holds off the whole restore and is
    // itself taken.
    Vector({'clk': 0, 'release1': 1, 'releaseIndex1': 1},
        {'quiesced': 1, 'canRestore': 0, 'canRelease1': 1, 'prefix0': 13}),
    Vector({'clk': 1}, {'allocatedMask': 13, 'allocatedCount': 3}),
    Vector({
      'clk': 0,
      'release1': 0
    }, {
      'canRestore': 1,
      'valid0': 0,
      'valid1': 0,
      'prefix0': 17,
      'prefix2': 17,
    }),
    Vector({'clk': 1}, {'allocatedMask': 17, 'allocatedCount': 2}),

    // Fresh offers resume from the restored ownership.
    Vector({'clk': 0, 'quiesce': 0, 'restore': 0, 'allocate1': 0},
        {'valid0': 1, 'index0': 2, 'valid1': 1, 'index1': 1, 'quiesced': 0}),
    Vector({'clk': 1}, {'allocatedMask': 17, 'retainedAllocationLanes': 3}),
  ];

  for (final readyValid in [false, true]) {
    final boundary = readyValid ? 'ready/valid' : 'direct actions';
    test('$boundary allocate, release, and restore across banks', () async {
      final dut = _PoolHarness(readyValid: readyValid);
      await dut.build();
      expect(dut.core.banks, everyElement(isA<ReadyValidMultiIndexPool>()));
      if (readyValid) {
        expect((dut.pool as ReadyValidBankedIndexPool).banks,
            same(dut.core.banks));
      }
      await SimCompare.checkFunctionalVector(dut, vectors);
      checkIverilogVector(dut, vectors);
    });

    // A prefetched bank rebuilds its free ring after reset, one row a cycle,
    // and takes no release meanwhile.
    test('$boundary release waits for the bank that owns its index', () async {
      final dut = _PoolHarness(
          readyValid: readyValid,
          initiallyAvailableIndices: [],
          bankImplementation: readyValidPrefetchedIndexPoolFunctor());
      await dut.build();
      expect(
          dut.core.banks, everyElement(isA<ReadyValidPrefetchedIndexPool>()));
      await SimCompare.checkFunctionalVector(dut, [
        Vector(_idle, {}),
        Vector({'clk': 1}, {'allocatedMask': 31}),
        Vector({'clk': 0, 'reset': 0, 'release0': 1, 'releaseIndex0': 2},
            {'canRelease0': 0, 'prefix0': 31}),
        Vector({'clk': 1}, {'allocatedMask': 31}),
        // Bank one, with two rows, finishes while bank zero still rebuilds.
        Vector({'clk': 0, 'release1': 1, 'releaseIndex1': 1},
            {'canRelease0': 0, 'canRelease1': 0}),
        Vector({'clk': 1}, {'allocatedMask': 31}),
        Vector({'clk': 0}, {'canRelease0': 0, 'canRelease1': 1}),
        Vector({'clk': 1}, {'allocatedMask': 29}),
        Vector({'clk': 0, 'release1': 0}, {'canRelease0': 1}),
        Vector({'clk': 1}, {'allocatedMask': 25, 'allocatedCount': 3}),
      ]);
    });
  }

  test('rejects actions and banks that do not fit the pool', () {
    BankedIndexPool build({
      int bankCount = 2,
      int restoreWidth = 5,
      int releaseLanes = 1,
      String allocationPolicyName = 'lowestFree',
      RestorableMultiIndexAllocatorFunctor? bankImplementation,
    }) =>
        BankedIndexPool(
          clk: Logic(),
          reset: Logic(),
          quiesce: Logic(),
          allocate: List.generate(bankCount, (_) => Logic()),
          release: List.generate(releaseLanes, (_) => Logic()),
          releaseIndices: [Logic(width: 3)],
          restore: Logic(),
          restoreMask: Logic(width: restoreWidth),
          capacity: 5,
          allocationPolicyName: allocationPolicyName,
          bankImplementation: bankImplementation,
        );

    expect(
        build().definitionName,
        'BankedIndexPool_C5_B2_R1_Iall_Minterleaved_PlowestFree_'
        'SflatBitmap');
    expect(
        build(bankImplementation: readyValidMultiIndexPoolModelFunctor)
            .definitionName,
        endsWith('_SflatBitmapModel'));
    expect(() => build(bankCount: 6), throwsArgumentError);
    expect(() => build(restoreWidth: 6), throwsArgumentError);
    expect(() => build(releaseLanes: 2), throwsArgumentError);
    expect(
        () => build(
            allocationPolicyName: 'roundRobin',
            bankImplementation: readyValidMultiIndexPoolModelFunctor),
        throwsArgumentError);
  });
}
