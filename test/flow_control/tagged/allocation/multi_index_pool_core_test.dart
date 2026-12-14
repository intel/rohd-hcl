// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_index_pool_core_test.dart
// Tests direct and ready/valid multi-lane index allocation actions.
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
  static const _capacity = 3;
  static const _lanes = 2;

  late final Module pool;

  _PoolHarness({required bool readyValid, RegisterFileFunctor? storage}) {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final quiesce = addInput('quiesce', Logic());
    final allocate = [
      for (var lane = 0; lane < _lanes; lane++)
        addInput('allocate$lane', Logic())
    ];
    final withdraw = [
      for (var lane = 0; lane < _lanes; lane++)
        addInput('withdraw$lane', Logic())
    ];
    final release = [
      for (var lane = 0; lane < _lanes; lane++)
        addInput('release$lane', Logic())
    ];
    final releaseIndices = [
      for (var lane = 0; lane < _lanes; lane++)
        addInput('releaseIndex$lane', Logic(width: 2), width: 2)
    ];
    final restore = addInput('restore', Logic());
    final restoreMask =
        addInput('restoreMask', Logic(width: _capacity), width: _capacity);

    final List<Logic> allocationValid;
    final List<Logic> allocationIndices;
    final Logic canRestore;
    final List<Logic> prefixes;
    if (readyValid) {
      final allocations = [
        for (final ready in allocate)
          ReadyAndValidInterface(Logic(width: 2))..ready.gets(ready)
      ];
      final releases = [
        for (var lane = 0; lane < _lanes; lane++)
          ReadyAndValidInterface(TagRelease(tagWidth: 2))
            ..valid.gets(release[lane])
            ..data.tag.gets(releaseIndices[lane])
      ];
      final restoreChannel = ReadyAndValidInterface(Logic(width: _capacity))
        ..valid.gets(restore)
        ..data.gets(restoreMask);
      final shell = ReadyValidMultiIndexPool(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        allocations: allocations,
        releases: releases,
        restore: restoreChannel,
        capacity: _capacity,
        allocationWithdraws: withdraw,
        storageImplementation: storage,
      );
      pool = shell;
      allocationValid = [for (final lane in allocations) lane.valid];
      allocationIndices = [for (final lane in allocations) lane.data];
      canRestore = restoreChannel.ready;
      prefixes = shell.allocatedMasksAfterAllocationPrefixes;
    } else {
      final core = MultiIndexPool(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        allocate: allocate,
        release: release,
        releaseIndices: releaseIndices,
        restore: restore,
        restoreMask: restoreMask,
        capacity: _capacity,
        allocationWithdraws: withdraw,
        storageImplementation: storage,
      );
      pool = core;
      allocationValid = core.allocationValid;
      allocationIndices = core.allocationIndices;
      canRestore = core.canRestore;
      prefixes = core.allocatedMasksAfterAllocationPrefixes;
    }

    for (var lane = 0; lane < _lanes; lane++) {
      addOutput('valid$lane') <= allocationValid[lane];
      addOutput('index$lane', width: 2) <= allocationIndices[lane];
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
    ]) {
      final status = pool.output(name);
      addOutput(name, width: status.width) <= status;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  final vectors = [
    Vector({
      'clk': 0,
      'reset': 1,
      'quiesce': 0,
      'allocate0': 0,
      'allocate1': 0,
      'withdraw0': 0,
      'withdraw1': 0,
      'release0': 0,
      'release1': 0,
      'releaseIndex0': 0,
      'releaseIndex1': 0,
      'restore': 0,
      'restoreMask': 4,
    }, {}),
    Vector({'clk': 1}, {'allocatedMask': 0, 'retainedAllocationLanes': 0}),

    // Lanes offer different indices; lane zero stalls and keeps its offer.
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
      'invalidAllocationSelections': 0,
    }),
    Vector({
      'clk': 1
    }, {
      'allocatedMask': 2,
      'allocatedCount': 1,
      'availableCount': 2,
      'retainedAllocationLanes': 1,
    }),
    Vector({'clk': 0}, {'valid0': 1, 'index0': 0, 'valid1': 1, 'index1': 2}),
    Vector({'clk': 1}, {'allocatedMask': 6, 'retainedAllocationLanes': 1}),

    // The retained offer reserves the last index, so lane one has no offer
    // and its allocate is ignored.
    Vector({'clk': 0}, {'valid0': 1, 'index0': 0, 'valid1': 0, 'prefix2': 6}),
    Vector({'clk': 1}, {'allocatedMask': 6, 'allocatedCount': 2}),
    Vector({'clk': 0, 'allocate0': 1, 'allocate1': 0},
        {'valid0': 1, 'index0': 0, 'prefix1': 7, 'exhausted': 0}),
    Vector({
      'clk': 1
    }, {
      'allocatedMask': 7,
      'allocatedCount': 3,
      'availableCount': 0,
      'exhausted': 1,
      'retainedAllocationLanes': 0,
      'valid0': 0,
      'valid1': 0,
    }),

    // Release lane zero precedes its duplicate on lane one, and an index
    // released and taken on one edge stays allocated.
    Vector({
      'clk': 0,
      'release0': 1,
      'releaseIndex0': 1,
      'release1': 1,
      'releaseIndex1': 1,
    }, {
      'doubleReleases': 2,
      'invalidReleases': 0,
      'prefix0': 5,
      'valid0': 1,
      'index0': 1,
      'valid1': 0,
      'prefix1': 7,
    }),
    Vector({'clk': 1}, {'allocatedMask': 7, 'allocatedCount': 3}),

    // An out-of-range release is reported; a valid one funds a fresh offer.
    Vector({
      'clk': 0,
      'allocate0': 0,
      'releaseIndex0': 3,
      'releaseIndex1': 2,
    }, {
      'invalidReleases': 1,
      'doubleReleases': 0,
      'prefix0': 3,
      'valid0': 1,
      'index0': 2,
      'valid1': 0,
    }),
    Vector({
      'clk': 1
    }, {
      'allocatedMask': 3,
      'allocatedCount': 2,
      'retainedAllocationLanes': 1
    }),

    // A restore offered before the pool is quiesced is ignored.
    Vector({'clk': 0, 'release0': 0, 'release1': 0, 'restore': 1},
        {'canRestore': 0, 'quiesced': 0, 'valid0': 1, 'index0': 2}),
    Vector({'clk': 1}, {'allocatedMask': 3}),

    // Withdrawal abandons the retained offer; an offered release still holds
    // off the restore and is itself taken.
    Vector({
      'clk': 0,
      'quiesce': 1,
      'withdraw0': 1,
      'release1': 1,
      'releaseIndex1': 0,
    }, {
      'valid0': 0,
      'quiesced': 1,
      'canRestore': 0,
      'prefix0': 2,
    }),
    Vector({
      'clk': 1
    }, {
      'allocatedMask': 2,
      'allocatedCount': 1,
      'retainedAllocationLanes': 0
    }),
    Vector({
      'clk': 0,
      'withdraw0': 0,
      'release1': 0
    }, {
      'quiesced': 1,
      'canRestore': 1,
      'valid0': 0,
      'valid1': 0,
      'prefix0': 4,
      'prefix2': 4,
    }),
    Vector({'clk': 1}, {'allocatedMask': 4, 'allocatedCount': 1}),

    // Fresh offers resume from the restored ownership.
    Vector({'clk': 0, 'quiesce': 0, 'restore': 0},
        {'valid0': 1, 'index0': 0, 'valid1': 1, 'index1': 1, 'quiesced': 0}),
    Vector({'clk': 1}, {'allocatedMask': 4, 'retainedAllocationLanes': 3}),
  ];

  for (final (:readyValid, :model) in [
    (readyValid: false, model: false),
    (readyValid: true, model: false),
    (readyValid: false, model: true),
    (readyValid: true, model: true),
  ]) {
    final boundary = readyValid ? 'ready/valid' : 'direct actions';
    final backing = model ? 'model' : 'flop';
    test('$boundary allocate, release, and restore with $backing ownership',
        () async {
      final dut = _PoolHarness(
          readyValid: readyValid,
          storage: model ? registerFileModelFunctor : null);
      await dut.build();
      await SimCompare.checkFunctionalVector(dut, vectors);
      if (model) {
        final core = readyValid
            ? dut.pool.subModules.whereType<MultiIndexPool>().single
            : dut.pool;
        expect(core.subModules.whereType<MemoryModel>(), hasLength(1));
      } else {
        checkIverilogVector(dut, vectors);
      }
    });
  }

  test('rejects payloads and policies that do not fit the pool', () {
    MultiIndexPool build({
      int restoreWidth = 3,
      int releaseLanes = 1,
      IndexAllocationGenerator generator = lowestFreeIndexAllocationGenerator,
    }) =>
        MultiIndexPool(
          clk: Logic(),
          reset: Logic(),
          quiesce: Logic(),
          allocate: [Logic()],
          release: List.generate(releaseLanes, (_) => Logic()),
          releaseIndices: [Logic(width: 2)],
          restore: Logic(),
          restoreMask: Logic(width: restoreWidth),
          capacity: 3,
          allocationGenerator: generator,
        );

    expect(
        build().definitionName,
        'MultiIndexPool_C3_A1_R1_Iall_PlowestFree_'
        'DN_MN_WN');
    expect(() => build(restoreWidth: 4), throwsArgumentError);
    expect(() => build(releaseLanes: 2), throwsArgumentError);
    expect(
        () => build(
            generator: (
                    {required available,
                    required accepted,
                    required clk,
                    required reset,
                    required name}) =>
                available),
        throwsArgumentError);
  });
}
