// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_scoreboard_core_test.dart
// Tests direct and ready/valid scoreboard actions and their ordering.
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

enum _Boundary { actions, modelBackedActions, readyValid }

class _ScoreboardHarness extends Module {
  static const capacity = 5;
  static const tagWidth = 3;

  _ScoreboardHarness(_Boundary boundary)
      : super(definitionName: 'MultiScoreboardHarness_${boundary.name}') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final markBusy = [
      for (var lane = 0; lane < 2; lane++) addInput('markBusy$lane', Logic()),
    ];
    final busyTags = [
      for (var lane = 0; lane < 2; lane++)
        addInput('busyTag$lane', Logic(width: tagWidth), width: tagWidth),
    ];
    final markReady = [
      for (var lane = 0; lane < 2; lane++) addInput('markReady$lane', Logic()),
    ];
    final readyTags = [
      for (var lane = 0; lane < 2; lane++)
        addInput('readyTag$lane', Logic(width: tagWidth), width: tagWidth),
    ];
    final queryTags = [
      for (var port = 0; port < 2; port++)
        addInput('queryTag$port', Logic(width: tagWidth), width: tagWidth),
    ];
    final restore = addInput('restore', Logic());
    final restoreBits =
        addInput('restoreBits', Logic(width: capacity), width: capacity);

    final Module scoreboard;
    final Logic alwaysReady;
    if (boundary == _Boundary.readyValid) {
      final busy = [
        for (var lane = 0; lane < 2; lane++)
          ReadyAndValidInterface(Logic(name: 'busy$lane', width: tagWidth))
            ..valid.gets(markBusy[lane])
            ..data.gets(busyTags[lane]),
      ];
      final ready = [
        for (var lane = 0; lane < 2; lane++)
          ReadyAndValidInterface(
              TagRelease(tagWidth: tagWidth, name: 'ready$lane'))
            ..valid.gets(markReady[lane]),
      ];
      for (var lane = 0; lane < 2; lane++) {
        ready[lane].data.tag <= readyTags[lane];
      }
      final restoreChannel = ReadyAndValidInterface(Logic(width: capacity))
        ..valid.gets(restore)
        ..data.gets(restoreBits);
      scoreboard = ReadyValidMultiScoreboard(
        clk: clk,
        reset: reset,
        markBusy: busy,
        markReady: ready,
        queryTags: queryTags,
        capacity: capacity,
        restore: restoreChannel,
      );
      alwaysReady = [
        for (final channel in busy) channel.ready,
        for (final channel in ready) channel.ready,
        restoreChannel.ready,
      ].reduce((left, right) => left & right);
    } else {
      scoreboard = MultiScoreboard(
        clk: clk,
        reset: reset,
        markBusy: markBusy,
        busyTags: busyTags,
        markReady: markReady,
        readyTags: readyTags,
        queryTags: queryTags,
        capacity: capacity,
        restore: restore,
        restoreBusyResources: restoreBits,
        storageImplementation: boundary == _Boundary.modelBackedActions
            ? registerFileModelFunctor
            : null,
      );
      // The core's actions have no admission condition.
      alwaysReady = Const(1);
    }

    addOutput('alwaysReady') <= alwaysReady;
    for (final name in [
      'busyResources',
      'busyResourcesAfterUpdates',
      'queryBusy',
      'invalidBusy',
      'duplicateBusy',
      'invalidReady',
      'duplicateReady',
      'invalidQueries',
    ]) {
      final status = scoreboard.output(name);
      addOutput(name, width: status.width) <= status;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  for (final boundary in _Boundary.values) {
    test('${boundary.name} order ready, busy, and restore updates', () async {
      final dut = _ScoreboardHarness(boundary);
      await dut.build();
      final vectors = [
        Vector({
          'clk': 0,
          'reset': 1,
          'markBusy0': 0,
          'busyTag0': 0,
          'markBusy1': 0,
          'busyTag1': 0,
          'markReady0': 0,
          'readyTag0': 0,
          'markReady1': 0,
          'readyTag1': 0,
          'queryTag0': 1,
          'queryTag1': 2,
          'restore': 0,
          'restoreBits': 0x11,
        }, {}),
        Vector({'clk': 1}, {'busyResources': 0}),
        // Two busy lanes reserve on one edge; queries see them at once.
        Vector({
          'clk': 0,
          'reset': 0,
          'markBusy0': 1,
          'busyTag0': 1,
          'markBusy1': 1,
          'busyTag1': 3,
        }, {
          'alwaysReady': 1,
          'busyResources': 0,
          'busyResourcesAfterUpdates': 0x0a,
          'queryBusy': 1,
          'invalidBusy': 0,
          'duplicateBusy': 0,
        }),
        Vector({'clk': 1}, {'busyResources': 0x0a}),
        // A ready and a busy update of one tag leave it busy, undiagnosed.
        Vector({
          'clk': 0,
          'markBusy1': 0,
          'markReady0': 1,
          'readyTag0': 1
        }, {
          'busyResourcesAfterUpdates': 0x0a,
          'queryBusy': 1,
          'duplicateBusy': 0,
          'duplicateReady': 0,
        }),
        Vector({'clk': 1}, {'busyResources': 0x0a}),
        // A later lane observes an earlier lane of the same kind.
        Vector({
          'clk': 0,
          'readyTag0': 4,
          'busyTag0': 2,
          'markBusy1': 1,
          'busyTag1': 2,
        }, {
          'busyResourcesAfterUpdates': 0x0e,
          'queryBusy': 3,
          'duplicateBusy': 2,
          'duplicateReady': 1,
        }),
        Vector({'clk': 1}, {'busyResources': 0x0e}),
        // Out-of-range updates are reported and change nothing.
        Vector({
          'clk': 0,
          'markBusy0': 0,
          'readyTag0': 6,
          'busyTag1': 7,
          'queryTag1': 7,
        }, {
          'alwaysReady': 1,
          'busyResourcesAfterUpdates': 0x0e,
          'queryBusy': 1,
          'invalidBusy': 2,
          'invalidReady': 1,
          'invalidQueries': 2,
          'duplicateBusy': 0,
          'duplicateReady': 0,
        }),
        Vector({'clk': 1}, {'busyResources': 0x0e}),
        // The last resource is below a capacity that is not a power of two.
        Vector({
          'clk': 0,
          'markReady0': 0,
          'markBusy1': 0,
          'markBusy0': 1,
          'busyTag0': 4,
          'queryTag1': 4,
        }, {
          'busyResourcesAfterUpdates': 0x1e,
          'queryBusy': 3,
          'invalidBusy': 0,
          'invalidQueries': 0,
        }),
        Vector({'clk': 1}, {'busyResources': 0x1e}),
        // A restore replaces the bitmap over the updates of the same edge.
        Vector({
          'clk': 0,
          'restore': 1,
          'busyTag0': 1,
          'markReady1': 1,
          'readyTag1': 2,
        }, {
          'busyResourcesAfterUpdates': 0x11,
          'queryBusy': 2,
          'duplicateBusy': 1,
          'duplicateReady': 0,
        }),
        Vector({'clk': 1}, {'busyResources': 0x11}),
        Vector({'clk': 0, 'restore': 0, 'markBusy0': 0, 'markReady1': 0},
            {'busyResourcesAfterUpdates': 0x11, 'queryBusy': 2}),
        Vector({'clk': 0, 'reset': 1}, {}),
        Vector({'clk': 1}, {'busyResources': 0}),
      ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      if (boundary == _Boundary.modelBackedActions) {
        final core = dut.subModules.whereType<MultiScoreboard>().single;
        expect(core.subModules.whereType<MemoryModel>(), hasLength(1));
      } else {
        checkIverilogVector(dut, vectors);
      }
    });
  }

  test('rejects an action without its payload and unrepresentable tags', () {
    MultiScoreboard create({
      int tagWidth = 2,
      Logic? restore,
      Logic? restoreBusyResources,
      List<Logic>? busyTags,
    }) =>
        MultiScoreboard(
          clk: Logic(),
          reset: Logic(),
          markBusy: [Logic()],
          busyTags: busyTags ?? [Logic(width: tagWidth)],
          markReady: [Logic()],
          readyTags: [Logic(width: tagWidth)],
          queryTags: [Logic(width: tagWidth)],
          capacity: 3,
          restore: restore,
          restoreBusyResources: restoreBusyResources,
        );

    expect(create, returnsNormally);
    expect(() => create(tagWidth: 1), throwsArgumentError);
    expect(() => create(restore: Logic()), throwsArgumentError);
    expect(() => create(busyTags: []), throwsArgumentError);
    expect(
        () => create(restore: Logic(), restoreBusyResources: Logic(width: 4)),
        throwsArgumentError);
    expect(
        create(restore: Logic(), restoreBusyResources: Logic(width: 3))
            .definitionName,
        isNot(create().definitionName));
  });
}
