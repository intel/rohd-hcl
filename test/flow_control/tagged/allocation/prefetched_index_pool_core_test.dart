// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// prefetched_index_pool_core_test.dart
// Tests prefetched index pool actions and their generated RTL.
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

class _PoolHarness extends Module {
  _PoolHarness({required bool readyValid}) {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final quiesce = addInput('quiesce', Logic());
    final allocate = addInput('allocate', Logic());
    final release = [
      for (var lane = 0; lane < 2; lane++) addInput('release$lane', Logic())
    ];
    final releaseIndex = [
      for (var lane = 0; lane < 2; lane++)
        addInput('releaseIndex$lane', Logic(width: 2), width: 2)
    ];
    final restore = addInput('restore', Logic());
    final restoreMask = addInput('restoreMask', Logic(width: 3), width: 3);

    final Module pool;
    final Logic allocationValid;
    final Logic allocatedIndex;
    final Logic canRelease;
    final Logic canRestore;
    final Logic maskAfterAllocation;
    final Logic retained;
    if (readyValid) {
      final allocation = ReadyAndValidInterface(Logic(width: 2))
        ..ready.gets(allocate);
      final releases = [
        for (var lane = 0; lane < 2; lane++)
          ReadyAndValidInterface(TagRelease(tagWidth: 2))
            ..valid.gets(release[lane])
            ..data.tag.gets(releaseIndex[lane])
      ];
      final restoration = ReadyAndValidInterface(Logic(width: 3))
        ..valid.gets(restore)
        ..data.gets(restoreMask);
      final shell = ReadyValidPrefetchedIndexPool(
          clk: clk,
          reset: reset,
          quiesce: quiesce,
          allocations: [allocation],
          releases: releases,
          restore: restoration,
          capacity: 3,
          memoryFunctor: synchronousRegisterFileFunctor,
          releaseBufferDepth: 2,
          initiallyAvailableIndices: [1, 2]);
      pool = shell;
      allocationValid = allocation.valid;
      allocatedIndex = allocation.data;
      canRelease = releases.first.ready;
      canRestore = restoration.ready;
      maskAfterAllocation = shell.allocatedMasksAfterAllocationPrefixes.last;
      retained = shell.retainedAllocationLanes;
    } else {
      final core = PrefetchedIndexPool(
          clk: clk,
          reset: reset,
          quiesce: quiesce,
          allocate: allocate,
          releases: release,
          releaseIndices: releaseIndex,
          restore: restore,
          restoreMask: restoreMask,
          capacity: 3,
          memoryFunctor: synchronousRegisterFileFunctor,
          releaseBufferDepth: 2,
          initiallyAvailableIndices: [1, 2]);
      pool = core;
      allocationValid = core.allocationValid;
      allocatedIndex = core.allocatedIndex;
      canRelease = core.canRelease;
      canRestore = core.canRestore;
      maskAfterAllocation = core.allocatedMaskAfterAllocation;
      retained = core.allocationRetained;
    }

    addOutput('allocationValid') <= allocationValid;
    addOutput('allocatedIndex', width: 2) <= allocatedIndex;
    addOutput('canRelease') <= canRelease;
    addOutput('canRestore') <= canRestore;
    addOutput('maskAfterAllocation', width: 3) <= maskAfterAllocation;
    addOutput('retained') <= retained;
    for (final status in [
      'allocatedMask',
      'allocatedCount',
      'exhausted',
      'quiesced',
      'rebuilding',
      'invalidReleases',
      'doubleReleases',
      'bufferedReleaseCount',
      'backingCount',
    ]) {
      final signal = pool.output(status);
      addOutput(status, width: signal.width) <= signal;
    }
  }
}

/// One clock cycle: [inputs] and the [before] checks apply while the clock is
/// low, and the [after] checks follow the rising edge.
List<Vector> _cycle(Map<String, dynamic> inputs,
        {Map<String, dynamic> before = const {},
        Map<String, dynamic> after = const {}}) =>
    [
      Vector({'clk': 0, ...inputs}, before),
      Vector({'clk': 1}, after),
    ];

void main() {
  tearDown(Simulator.reset);

  final vectors = [
    ..._cycle({
      'reset': 1,
      'quiesce': 0,
      'allocate': 0,
      'release0': 0,
      'release1': 0,
      'releaseIndex0': 0,
      'releaseIndex1': 0,
      'restore': 0,
      'restoreMask': 0,
    }, after: {
      'rebuilding': 1,
      'allocatedMask': 1,
      'allocationValid': 0
    }),
    // Every action is ignored while the ring is rebuilt.
    ..._cycle({'reset': 0, 'allocate': 1, 'release0': 1, 'restore': 1},
        before: {'allocationValid': 0, 'canRelease': 0, 'canRestore': 0},
        after: {'allocatedMask': 1, 'rebuilding': 1}),
    ..._cycle({'allocate': 0, 'release0': 0, 'restore': 0}),
    ..._cycle({}, after: {'rebuilding': 0, 'backingCount': 2, 'canRelease': 1}),
    ..._cycle({}, after: {'allocationValid': 0, 'backingCount': 1}),
    ..._cycle({},
        after: {'allocationValid': 1, 'allocatedIndex': 1, 'backingCount': 0}),
    // A stalled offer is held and allocates nothing.
    ..._cycle({},
        before: {'retained': 1},
        after: {'allocationValid': 1, 'allocatedIndex': 1, 'allocatedMask': 1}),
    ..._cycle({'allocate': 1},
        before: {'retained': 0, 'maskAfterAllocation': 3},
        after: {'allocationValid': 1, 'allocatedIndex': 2, 'allocatedMask': 3}),
    ..._cycle({},
        after: {'allocationValid': 0, 'allocatedMask': 7, 'exhausted': 1}),
    // An allocate without an offer is ignored.
    ..._cycle({},
        before: {'allocationValid': 0},
        after: {'allocatedMask': 7, 'allocatedCount': 3}),
    // Both lanes release on one edge and fill the staging queue.
    ..._cycle({
      'allocate': 0,
      'release0': 1,
      'releaseIndex0': 2,
      'release1': 1,
      'releaseIndex1': 0,
    }, before: {
      'canRelease': 1,
      'maskAfterAllocation': 2
    }, after: {
      'allocatedMask': 2,
      'bufferedReleaseCount': 2,
      'canRelease': 0,
      'exhausted': 0,
    }),
    // A release offered while the queue cannot take a full bundle is ignored.
    ..._cycle({
      'releaseIndex0': 1,
      'release1': 0
    }, before: {
      'canRelease': 0
    }, after: {
      'allocatedMask': 2,
      'bufferedReleaseCount': 1,
      'backingCount': 1,
      'canRelease': 1,
    }),
    // The lower lane owns an index released by both lanes.
    ..._cycle({'release1': 1, 'releaseIndex1': 1},
        before: {'canRelease': 1, 'doubleReleases': 2, 'invalidReleases': 0},
        after: {'allocatedMask': 0}),
    // Index 3 is outside a pool of three.
    ..._cycle({'releaseIndex0': 3, 'release1': 0},
        before: {'invalidReleases': 1, 'doubleReleases': 0},
        after: {'allocatedMask': 0, 'allocationValid': 1, 'allocatedIndex': 2}),
    // Released indices return in release order.
    ..._cycle({'release0': 0, 'allocate': 1},
        after: {'allocatedIndex': 0, 'allocatedMask': 4}),
    ..._cycle({},
        after: {'allocationValid': 1, 'allocatedIndex': 1, 'allocatedMask': 5}),
    // A restore is ignored until the prefetched index has been taken.
    ..._cycle({'allocate': 0, 'quiesce': 1, 'restore': 1, 'restoreMask': 6},
        before: {'quiesced': 0, 'canRestore': 0}, after: {'allocatedMask': 5}),
    ..._cycle({'allocate': 1, 'restore': 0},
        after: {'allocatedMask': 7, 'quiesced': 1, 'canRestore': 1}),
    // An offered release takes priority over a restore on the same edge.
    ..._cycle({'allocate': 0, 'restore': 1, 'release0': 1, 'releaseIndex0': 1},
        before: {'canRelease': 1, 'canRestore': 0},
        after: {'allocatedMask': 5, 'bufferedReleaseCount': 1, 'quiesced': 0}),
    ..._cycle({'release0': 0},
        before: {'canRestore': 0},
        after: {'quiesced': 1, 'canRestore': 1, 'backingCount': 1}),
    ..._cycle({}, before: {
      'canRestore': 1,
      'maskAfterAllocation': 6
    }, after: {
      'allocatedMask': 6,
      'rebuilding': 1,
      'canRelease': 0,
      'quiesced': 0,
      'backingCount': 0,
    }),
    ..._cycle({'restore': 0, 'quiesce': 0}),
    ..._cycle({}),
    ..._cycle({}, after: {'rebuilding': 0, 'backingCount': 1}),
    ..._cycle({}),
    ..._cycle({}, after: {'allocationValid': 1, 'allocatedIndex': 0}),
    ..._cycle({'allocate': 1},
        after: {'allocationValid': 0, 'allocatedMask': 7, 'exhausted': 1}),
  ];
  for (final readyValid in [false, true]) {
    final boundary = readyValid ? 'ready/valid' : 'direct actions';
    test('pool prefetches, stages releases, and restores: $boundary', () async {
      final dut = _PoolHarness(readyValid: readyValid);
      await dut.build();
      await SimCompare.checkFunctionalVector(dut, vectors);
      checkIverilogVector(dut, vectors);
    });
  }

  test('pool rejects a prefetch depth beyond its capacity', () {
    expect(
      () => PrefetchedIndexPool(
        clk: Logic(),
        reset: Logic(),
        quiesce: Logic(),
        allocate: Logic(),
        releases: [Logic()],
        releaseIndices: [Logic(width: 2)],
        restore: Logic(),
        restoreMask: Logic(width: 3),
        capacity: 3,
        prefetchDepth: 4,
        memoryFunctor: synchronousRegisterFileFunctor,
      ),
      throwsArgumentError,
    );
  });
}
