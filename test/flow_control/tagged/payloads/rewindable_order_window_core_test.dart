// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// rewindable_order_window_core_test.dart
// Tests direct and ready/valid order-window actions and checkpoints.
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

class _WindowHarness extends Module {
  _WindowHarness({
    required bool readyValid,
    required bool allowRetireWithRewind,
  }) {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final flush = addInput('flush', Logic());
    final enqueue = addInput('enqueue', Logic());
    final retire = addInput('retire', Logic());
    final rewind = addInput('rewind', Logic());
    final retireCount = addInput('retireCount', Logic(width: 8), width: 8);
    final checkpoint = OrderedTag(tagWidth: 2, ageWidth: 3);
    checkpoint.tag <= addInput('rewindTag', Logic(width: 2), width: 2);
    checkpoint.age <= addInput('rewindAge', Logic(width: 3), width: 3);
    final lanes = CompactedLanes(
      TypedLogicArray<Logic, LogicValue>(
          [2], ({name}) => Logic(name: name, width: 8)),
      countWidth: 6,
    );
    lanes.validCount <= addInput('laneCount', Logic(width: 6), width: 6);
    lanes.consumedMask <= Const(0, width: 2);
    for (var lane = 0; lane < lanes.laneCount; lane++) {
      lanes.lanes.arrayElements[lane] <=
          addInput('lane$lane', Logic(width: 8), width: 8);
    }

    final Module window;
    final Logic canEnqueue;
    final Logic canRetire;
    final Logic canRewind;
    final CompactedLanes<Logic> head;
    final List<OrderedTag> checkpoints;
    if (readyValid) {
      final enqueueChannel = IrrevocableReadyValidInterface(lanes);
      enqueueChannel.valid <= enqueue;
      final retireChannel = ReadyAndValidInterface(retireCount);
      retireChannel.valid <= retire;
      final rewindChannel = ReadyAndValidInterface(checkpoint);
      rewindChannel.valid <= rewind;
      final shell = ReadyValidRewindableOrderWindow(
        clk: clk,
        reset: reset,
        flush: flush,
        enqueue: enqueueChannel,
        retire: retireChannel,
        rewind: rewindChannel,
        capacity: 3,
        sequenceWidth: 3,
        allowRetireWithRewind: allowRetireWithRewind,
      );
      window = shell;
      canEnqueue = enqueueChannel.ready;
      canRetire = retireChannel.ready;
      canRewind = rewindChannel.ready;
      head = shell.headWindow;
      checkpoints = shell.tailCheckpointsAfterLanePrefixes;
    } else {
      final core = RewindableOrderWindow(
        clk: clk,
        reset: reset,
        flush: flush,
        enqueue: enqueue,
        enqueueData: lanes,
        retire: retire,
        retireCount: retireCount,
        rewind: rewind,
        rewindCheckpoint: checkpoint,
        capacity: 3,
        sequenceWidth: 3,
        allowRetireWithRewind: allowRetireWithRewind,
      );
      window = core;
      canEnqueue = core.canEnqueue;
      canRetire = core.canRetire;
      canRewind = core.canRewind;
      head = core.headWindow;
      checkpoints = core.tailCheckpointsAfterLanePrefixes;
    }

    addOutput('canEnqueue') <= canEnqueue;
    addOutput('canRetire') <= canRetire;
    addOutput('canRewind') <= canRewind;
    addOutput('visibleCount', width: head.countWidth) <= head.validCount;
    for (var lane = 0; lane < head.laneCount; lane++) {
      addOutput('head$lane', width: 8) <= head.lanes.arrayElements[lane];
    }
    for (var prefix = 0; prefix < checkpoints.length; prefix++) {
      addOutput('tag$prefix', width: 2) <= checkpoints[prefix].tag;
      addOutput('age$prefix', width: 3) <= checkpoints[prefix].age;
    }
    for (final name in [
      'occupancy',
      'invalidEnqueueCount',
      'invalidRetireCount',
      'invalidRewind',
    ]) {
      final status = window.output(name);
      addOutput(name, width: status.width) <= status;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  for (final readyValid in [false, true]) {
    for (final allowRetireWithRewind in [false, true]) {
      final boundary = readyValid ? 'ready/valid' : 'direct actions';
      test(
          '$boundary retains order through replacement and rewind, '
          'retireWithRewind=$allowRetireWithRewind', () async {
        final dut = _WindowHarness(
          readyValid: readyValid,
          allowRetireWithRewind: allowRetireWithRewind,
        );
        await dut.build();
        final firstLane = LogicValue.ofString('10xz0101');
        final vectors = [
          Vector({
            'clk': 0,
            'reset': 1,
            'flush': 0,
            'enqueue': 0,
            'retire': 0,
            'retireCount': 1,
            'rewind': 0,
            'rewindTag': 0,
            'rewindAge': 3,
            'laneCount': 2,
            'lane0': firstLane,
            'lane1': 0x22,
          }, {}),
          Vector({'clk': 1}, {'occupancy': 0, 'tag0': 0, 'age0': 0}),
          Vector({'clk': 0, 'reset': 0, 'enqueue': 1},
              {'canEnqueue': 1, 'tag1': 1, 'age1': 1, 'tag2': 2, 'age2': 2}),
          Vector({'clk': 1},
              {'occupancy': 2, 'visibleCount': 2, 'head0': firstLane}),
          Vector({'clk': 0, 'lane0': 0x33, 'lane1': 0x44},
              {'canEnqueue': 0, 'tag2': 1, 'age2': 4}),
          Vector({'clk': 1}, {'occupancy': 2, 'age0': 2, 'head0': firstLane}),
          Vector({'clk': 0, 'retire': 1}, {'canEnqueue': 1, 'canRetire': 1}),
          Vector({
            'clk': 1
          }, {
            'occupancy': 3,
            'tag0': 1,
            'age0': 4,
            'head0': 0x22,
            'head1': 0x33
          }),
          Vector({
            'clk': 0,
            'enqueue': 0,
            'rewind': 1
          }, {
            'canEnqueue': 0,
            'canRetire': allowRetireWithRewind ? 1 : 0,
            'canRewind': 1,
            'invalidRewind': 0,
          }),
          Vector({
            'clk': 1
          }, {
            'occupancy': allowRetireWithRewind ? 1 : 2,
            'head0': allowRetireWithRewind ? 0x33 : 0x22,
            'tag0': 0,
            'age0': 3,
          }),
          Vector({'clk': 0, 'rewindTag': 2, 'retire': 0},
              {'canEnqueue': 0, 'invalidRewind': 1}),
          Vector({'clk': 1}, {'age0': 3}),
          Vector({
            'clk': 0,
            'rewind': 0,
            'retire': 1,
            'retireCount': 0x81,
          }, {
            'invalidRetireCount': 1
          }),
          Vector({'clk': 1}, {'occupancy': 0, 'visibleCount': 0}),
          Vector({'clk': 0, 'retire': 0, 'enqueue': 1, 'laneCount': 0x22},
              {'canEnqueue': 1, 'invalidEnqueueCount': 1, 'age2': 3}),
          Vector({'clk': 1}, {'occupancy': 0, 'age0': 3}),
          Vector({'clk': 0, 'laneCount': 1}, {'invalidEnqueueCount': 0}),
          Vector({'clk': 1}, {'occupancy': 1, 'age0': 4}),
          Vector({'clk': 0, 'flush': 1, 'rewind': 1, 'retire': 1},
              {'canEnqueue': 0, 'canRetire': 0, 'canRewind': 0}),
          Vector({'clk': 1}, {'occupancy': 0, 'age0': 4}),
        ];
        await SimCompare.checkFunctionalVector(dut, vectors);
        checkIverilogVector(dut, vectors);
      });
    }
  }
}
