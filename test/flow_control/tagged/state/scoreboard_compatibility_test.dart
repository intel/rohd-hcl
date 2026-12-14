// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// scoreboard_compatibility_test.dart
// Tests for scoreboard compatibility.
//
// 2026 October 9
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

class _ScoreboardHarness extends Module {
  _ScoreboardHarness(int capacity, int tagWidth)
      : super(
            name: 'scoreboard_harness',
            definitionName: 'ScoreboardHarness_C${capacity}_T$tagWidth') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final busy = ReadyAndValidInterface(Logic(width: tagWidth));
    final ready = ReadyAndValidInterface(TagRelease(tagWidth: tagWidth));
    busy.valid <= addInput('busyValid', Logic());
    busy.data <= addInput('busyTag', Logic(width: tagWidth), width: tagWidth);
    ready.valid <= addInput('readyValid', Logic());
    ready.data.tag <=
        addInput('readyTag', Logic(width: tagWidth), width: tagWidth);
    final scoreboard = Scoreboard(
      clk: clk,
      reset: reset,
      markBusy: busy,
      markReady: ready,
      queryTags: [
        for (var tag = 0; tag < 1 << tagWidth; tag++)
          Const(tag, width: tagWidth)
      ],
      capacity: capacity,
    );
    addOutput('busyReady') <= busy.ready;
    addOutput('readyReady') <= ready.ready;
    for (final name in [
      'busyResources',
      'queryBusy',
      'invalidBusy',
      'duplicateBusy',
      'invalidReady',
      'duplicateReady',
    ]) {
      final result = scoreboard.output(name);
      addOutput(name, width: result.width) <= result;
    }
  }
}

List<Vector> _scoreboardVectors(int capacity, int tagWidth) {
  final vectors = [
    Vector({
      'clk': 0,
      'reset': 1,
      'busyValid': 0,
      'busyTag': 0,
      'readyValid': 0,
      'readyTag': 0,
    }, {}),
    Vector({'clk': 1}, {}),
  ];
  var busyMask = 0;
  void cycle(int busyValid, int busyTag, int readyValid, int readyTag,
      {bool reset = false}) {
    final busyAccepted = busyValid != 0 && busyTag < capacity;
    final readyAccepted = readyValid != 0 && readyTag < capacity;
    final replacement = busyAccepted && readyAccepted && busyTag == readyTag;
    final busyWasSet = (busyMask & (1 << busyTag)) != 0;
    final readyWasSet = (busyMask & (1 << readyTag)) != 0;
    final next = (busyMask & ~(readyAccepted ? 1 << readyTag : 0)) |
        (busyAccepted ? 1 << busyTag : 0);
    final inputs = {
      'clk': 0,
      'reset': reset ? 1 : 0,
      'busyValid': busyValid,
      'busyTag': busyTag,
      'readyValid': readyValid,
      'readyTag': readyTag,
    };
    vectors
      ..add(Vector(inputs, {
        'busyReady': 1,
        'readyReady': 1,
        'busyResources': busyMask,
        'queryBusy': next,
        'invalidBusy': busyValid != 0 && !busyAccepted ? 1 : 0,
        'duplicateBusy': busyAccepted && busyWasSet && !replacement ? 1 : 0,
        'invalidReady': readyValid != 0 && !readyAccepted ? 1 : 0,
        'duplicateReady': readyAccepted && !readyWasSet ? 1 : 0,
      }))
      ..add(Vector({...inputs, 'clk': 1}, {}));
    busyMask = reset ? 0 : next;
  }

  for (var tag = 0; tag < capacity; tag++) {
    cycle(1, tag, 0, 0);
  }
  expect(busyMask, (1 << capacity) - 1,
      reason: 'The reference trace must reach exact full capacity.');
  cycle(0, 0, 0, 0);
  cycle(1, 0, 1, 0);
  for (var busyTag = 0; busyTag < 1 << tagWidth; busyTag++) {
    for (var readyTag = 0; readyTag < 1 << tagWidth; readyTag++) {
      cycle(1, busyTag, 1, readyTag);
    }
  }
  final random = Random(73);
  for (var index = 0; index < 64; index++) {
    cycle(random.nextInt(2), random.nextInt(1 << tagWidth), random.nextInt(2),
        random.nextInt(1 << tagWidth),
        reset: index == 31);
  }
  cycle(0, 0, 0, 0);
  return vectors;
}

void main() {
  tearDown(Simulator.reset);

  // Check every same-edge tag pairing, over-wide invalid tags, reset, and full
  // occupancy against the scalar contract in both simulation backends.
  for (final capacity in [1, 2, 3, 4]) {
    final minimumWidth = max(1, capacity.log2Ceil);
    for (final tagWidth in [minimumWidth, minimumWidth + 1]) {
      test('scalar scoreboard contract C$capacity T$tagWidth', () async {
        final harness = _ScoreboardHarness(capacity, tagWidth);
        await harness.build();
        final scoreboard = harness.subModules.whereType<Scoreboard>().single;
        expect(scoreboard.inputs, contains('mark_busy_valid'));
        expect(scoreboard.outputs, contains('mark_busy_ready'));
        expect(scoreboard.inputs, contains('mark_ready_valid'));
        expect(scoreboard.outputs, contains('mark_ready_ready'));
        final vectors = _scoreboardVectors(capacity, tagWidth);
        await SimCompare.checkFunctionalVector(harness, vectors);
        checkIverilogVector(harness, vectors);
      });
    }
  }
}
