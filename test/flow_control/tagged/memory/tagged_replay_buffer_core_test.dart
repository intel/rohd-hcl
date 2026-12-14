// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_replay_buffer_core_test.dart
// Tests scheduled replay actions and their generated RTL.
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

class _ReplayHarness extends Module {
  _ReplayHarness({required bool readyValid}) {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final enqueue = addInput('enqueue', Logic());
    final dequeue = addInput('dequeue', Logic());
    final cancel = addInput('cancel', Logic());
    final selectedTag = addInput('selectedTag', Logic(width: 2), width: 2);
    final cancelTag = addInput('cancelTag', Logic(width: 2), width: 2);
    final incoming = TaggedReplay(Logic(width: 8), tagWidth: 2, reasonWidth: 2);
    incoming.data <= addInput('dataIn', Logic(width: 8), width: 8);
    incoming.tag <= addInput('tagIn', Logic(width: 2), width: 2);
    incoming.reason <= addInput('reasonIn', Logic(width: 2), width: 2);

    final Module replay;
    final Logic canEnqueue;
    final Logic validOut;
    final TaggedReplay<Logic> offer;
    if (readyValid) {
      final upstream = ReadyAndValidInterface(incoming)..valid.gets(enqueue);
      final downstream = ReadyAndValidInterface(incoming.cloneTyped())
        ..ready.gets(dequeue);
      final cancellation = ReadyAndValidInterface(TagCancel(tagWidth: 2));
      cancellation.valid <= cancel;
      cancellation.data.tag <= cancelTag;
      cancellation.data.reason <= Const(0);
      replay = ReadyValidTaggedReplayBuffer(
        clk: clk,
        reset: reset,
        upstream: upstream,
        cancel: cancellation,
        selectedTag: selectedTag,
        downstream: downstream,
        tagCount: 3,
        backoffCycles: 1,
      );
      canEnqueue = upstream.ready;
      validOut = downstream.valid;
      offer = downstream.data;
    } else {
      final core = TaggedReplayBuffer(
        clk: clk,
        reset: reset,
        enqueue: enqueue,
        enqueueData: incoming,
        dequeue: dequeue,
        selectedTag: selectedTag,
        cancel: cancel,
        cancelTag: cancelTag,
        tagCount: 3,
        backoffCycles: 1,
      );
      replay = core;
      canEnqueue = core.canEnqueue;
      validOut = core.outputValid;
      offer = core.selectedReplay;
    }

    addOutput('canEnqueue') <= canEnqueue;
    addOutput('validOut') <= validOut;
    addOutput('dataOut', width: 8) <= offer.data;
    addOutput('tagOut', width: 2) <= offer.tag;
    addOutput('reasonOut', width: 2) <= offer.reason;
    for (final status in [
      'occupancy',
      'invalidReplayTag',
      'invalidSelectedTag',
      'invalidCancelTag',
      'cancelMiss',
    ]) {
      final signal = replay.output(status);
      addOutput(status, width: signal.width) <= signal;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  final vectors = [
    Vector({
      'clk': 0,
      'reset': 1,
      'enqueue': 0,
      'tagIn': 3,
      'dataIn': 0,
      'reasonIn': 0,
      'selectedTag': 3,
      'dequeue': 0,
      'cancel': 0,
      'cancelTag': 3,
    }, {}),
    Vector({'clk': 1}, {'occupancy': 0, 'validOut': 0}),
    Vector({
      'clk': 0,
      'reset': 0,
      'enqueue': 1,
      'dequeue': 1,
      'cancel': 1
    }, {
      'canEnqueue': 0,
      'invalidReplayTag': 1,
      'invalidSelectedTag': 1,
      'invalidCancelTag': 1,
    }),
    Vector({'clk': 1}, {'occupancy': 0}),
    Vector({
      'clk': 0,
      'tagIn': 1,
      'dataIn': 0x31,
      'reasonIn': 1,
      'selectedTag': 1,
      'cancel': 0,
      'dequeue': 0,
    }, {
      'canEnqueue': 1
    }),
    Vector({'clk': 1}, {'occupancy': 1, 'validOut': 0}),
    Vector({'clk': 0, 'dataIn': 0x42, 'reasonIn': 2, 'dequeue': 1},
        {'canEnqueue': 0, 'validOut': 0}),
    Vector({'clk': 1},
        {'validOut': 1, 'dataOut': 0x31, 'tagOut': 1, 'reasonOut': 1}),
    Vector({'clk': 0, 'dequeue': 0}, {'canEnqueue': 0}),
    Vector({'clk': 1}, {'validOut': 1, 'dataOut': 0x31}),
    Vector({'clk': 0, 'dequeue': 1}, {'canEnqueue': 1, 'dataOut': 0x31}),
    Vector({'clk': 1}, {'occupancy': 1, 'validOut': 0}),
    Vector({'clk': 0, 'enqueue': 0, 'dequeue': 0}, {}),
    Vector({'clk': 1}, {'validOut': 1, 'dataOut': 0x42, 'reasonOut': 2}),
    Vector({
      'clk': 0,
      'cancel': 1,
      'cancelTag': 1,
      'enqueue': 1,
      'dataIn': 0x53,
    }, {
      'canEnqueue': 1,
      'validOut': 1,
      'dataOut': 0x42,
      'cancelMiss': 0
    }),
    Vector({'clk': 1}, {'occupancy': 0, 'validOut': 0, 'cancelMiss': 1}),
  ];
  for (final readyValid in [false, true]) {
    final boundary = readyValid ? 'ready/valid' : 'direct actions';
    test('replay honors backoff, replacement, and cancellation: $boundary',
        () async {
      final dut = _ReplayHarness(readyValid: readyValid);
      await dut.build();
      await SimCompare.checkFunctionalVector(dut, vectors);
      checkIverilogVector(dut, vectors);
    });
  }

  test('scheduled replay rejects a tag width that cannot name every entry', () {
    expect(
      () => TaggedReplayBuffer(
        clk: Logic(),
        reset: Logic(),
        enqueue: Logic(),
        enqueueData: TaggedReplay(Logic(width: 8), tagWidth: 1),
        dequeue: Logic(),
        selectedTag: Logic(),
        cancel: Logic(),
        cancelTag: Logic(),
        tagCount: 3,
      ),
      throwsArgumentError,
    );
  });
}
