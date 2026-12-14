// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_completion_buffer_core_test.dart
// Tests scheduled completion storage and irrevocable cancellation timing.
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

class _CompletionHarness extends Module {
  _CompletionHarness(
      {required bool scheduled, bool qualifiedSelection = false}) {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final enqueue = addInput('enqueue', Logic());
    final cancel = addInput('cancel', Logic());
    final selectedTag = addInput('selectedTag', Logic(width: 2), width: 2);
    final selectEnable =
        qualifiedSelection ? addInput('selectEnable', Logic()) : null;
    final cancelTag = addInput('cancelTag', Logic(width: 2), width: 2);
    final incoming = TaggedCompletion<Logic>(
      LogicStructure([
        Logic(name: 'value', width: 4),
        Logic(name: 'status', width: 4),
      ], name: 'word'),
      tagWidth: 2,
    );
    incoming.data <= addInput('dataIn', Logic(width: 8), width: 8);
    incoming.tag <= addInput('tagIn', Logic(width: 2), width: 2);
    incoming.finalBeat <= addInput('finalIn', Logic());

    final Module buffer;
    final Logic readyIn;
    final Logic cancelReady;
    final Logic validOut;
    final TaggedCompletion<Logic> offer;
    if (scheduled) {
      final core = TaggedCompletionBuffer(
        clk: clk,
        reset: reset,
        enqueue: enqueue,
        enqueueData: incoming,
        selectedTag: selectedTag,
        selectEnable: selectEnable,
        cancel: cancel,
        cancelTag: cancelTag,
        tagCount: 3,
        depthPerTag: 2,
      );
      buffer = core;
      readyIn = core.canEnqueue;
      cancelReady = core.canCancel;
      validOut = core.outputValid;
      offer = core.selectedCompletion;
    } else {
      final upstream = ValidThenReadyInterface(incoming);
      upstream.valid <= enqueue;
      final cancellation = ReadyAndValidInterface(TagCancel(tagWidth: 2));
      cancellation.valid <= cancel;
      cancellation.data.tag <= cancelTag;
      cancellation.data.reason <= Const(0);
      final downstream = ValidThenReadyInterface(
          TaggedCompletion<Logic>(Logic(width: 8), tagWidth: 2));
      downstream.ready <= addInput('take', Logic()) & downstream.valid;
      buffer = ReadyValidTaggedCompletionBuffer(
        clk: clk,
        reset: reset,
        upstream: upstream,
        cancel: cancellation,
        selectedTag: selectedTag,
        selectEnable: selectEnable,
        downstream: downstream,
        tagCount: 3,
        depthPerTag: 2,
      );
      readyIn = upstream.ready;
      cancelReady = cancellation.ready;
      validOut = downstream.valid;
      offer = downstream.data;
    }

    addOutput('readyIn') <= readyIn;
    addOutput('cancelReady') <= cancelReady;
    addOutput('validOut') <= validOut;
    addOutput('dataOut', width: 8) <= offer.data;
    addOutput('tagOut', width: 2) <= offer.tag;
    addOutput('finalOut') <= offer.finalBeat;
    for (final name in ['occupancy', 'completionCanceled', 'cancelMiss']) {
      final signal = buffer.output(name);
      addOutput(name, width: signal.width) <= signal;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  test('scheduled completion takes each selected beat without hold logic',
      () async {
    final dut = _CompletionHarness(scheduled: true);
    await dut.build();
    final core =
        dut.subModules.whereType<TaggedCompletionBuffer<Logic>>().single;
    expect(core.tryInput('dequeue'), isNull);
    expect(dut.dumpSystemVerilog(), isNot(contains('selection_retained')));

    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'enqueue': 0,
        'cancel': 0,
        'selectedTag': 0,
        'cancelTag': 0,
        'tagIn': 1,
        'dataIn': 0x31,
        'finalIn': 0,
      }, {}),
      Vector({'clk': 1}, {'validOut': 0, 'cancelReady': 1}),
      Vector({'clk': 0, 'reset': 0, 'enqueue': 1}, {'readyIn': 1}),
      Vector({'clk': 1}, {'occupancy': 1, 'validOut': 0}),
      Vector(
          {'clk': 0, 'tagIn': 2, 'dataIn': 0x42, 'finalIn': 1}, {'readyIn': 1}),
      Vector({'clk': 1}, {'occupancy': 2, 'validOut': 0}),
      Vector({'clk': 0, 'enqueue': 0, 'selectedTag': 2},
          {'validOut': 1, 'dataOut': 0x42, 'tagOut': 2, 'finalOut': 1}),
      Vector({'clk': 1}, {'occupancy': 1, 'validOut': 0}),
      Vector({'clk': 0, 'selectedTag': 1},
          {'validOut': 1, 'dataOut': 0x31, 'tagOut': 1, 'finalOut': 0}),
      Vector({'clk': 1}, {'occupancy': 0, 'validOut': 0}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    checkIverilogVector(dut, vectors);
  });

  test('held completion transfers before cancellation with valid-first ready',
      () async {
    final dut = _CompletionHarness(scheduled: false);
    await dut.build();
    final first = LogicValue.ofString('10xz0101');
    final stored = LogicValue.ofString('10xx0101');
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'enqueue': 0,
        'take': 0,
        'cancel': 0,
        'selectedTag': 2,
        'cancelTag': 1,
        'tagIn': 1,
        'dataIn': first,
        'finalIn': 0,
      }, {}),
      Vector({'clk': 1}, {'validOut': 0, 'cancelReady': 1}),
      Vector({'clk': 0, 'reset': 0, 'enqueue': 1}, {'readyIn': 1}),
      Vector({'clk': 1}, {'occupancy': 1}),
      Vector({'clk': 0, 'dataIn': 0x42, 'finalIn': 1}, {}),
      Vector({'clk': 1}, {'occupancy': 2, 'readyIn': 0}),
      Vector({'clk': 0, 'enqueue': 0, 'selectedTag': 1},
          {'validOut': 1, 'tagOut': 1, 'dataOut': stored, 'finalOut': 0}),
      Vector({'clk': 1}, {'cancelReady': 0}),
      Vector({'clk': 0, 'selectedTag': 2, 'cancel': 1},
          {'validOut': 1, 'tagOut': 1, 'dataOut': stored, 'cancelReady': 0}),
      Vector({'clk': 1}, {'occupancy': 2}),
      Vector({
        'clk': 0,
        'take': 1,
        'enqueue': 1,
        'dataIn': 0x53
      }, {
        'validOut': 1,
        'tagOut': 1,
        'dataOut': stored,
        'finalOut': 0,
        'cancelReady': 0,
        'readyIn': 1,
        'completionCanceled': 0,
      }),
      Vector({'clk': 1}, {'occupancy': 2, 'cancelReady': 1}),
      Vector({
        'clk': 0,
        'selectedTag': 1,
        'dataIn': 0x64
      }, {
        'validOut': 0,
        'cancelReady': 1,
        'readyIn': 1,
        'completionCanceled': 1,
        'cancelMiss': 0,
      }),
      Vector({'clk': 1}, {'occupancy': 0, 'validOut': 0}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    checkIverilogVector(dut, vectors);
  });

  test('disabled selection suppresses new offers without dropping held beats',
      () async {
    final dut = _CompletionHarness(scheduled: false, qualifiedSelection: true);
    await dut.build();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'enqueue': 0,
        'take': 0,
        'cancel': 0,
        'selectedTag': 1,
        'selectEnable': 0,
        'cancelTag': 0,
        'tagIn': 1,
        'dataIn': 0x31,
        'finalIn': 1,
      }, {}),
      Vector({'clk': 1}, {'validOut': 0}),
      Vector({'clk': 0, 'reset': 0, 'enqueue': 1}, {'readyIn': 1}),
      Vector({'clk': 1}, {'validOut': 0, 'occupancy': 1}),
      Vector({'clk': 0, 'tagIn': 2, 'dataIn': 0x42}, {'readyIn': 1}),
      Vector({'clk': 1}, {'validOut': 0, 'occupancy': 2}),
      Vector({'clk': 0, 'enqueue': 0, 'selectEnable': 1},
          {'validOut': 1, 'tagOut': 1, 'dataOut': 0x31}),
      Vector({'clk': 1}, {}),
      Vector({'clk': 0, 'selectedTag': 2, 'selectEnable': 0},
          {'validOut': 1, 'tagOut': 1, 'dataOut': 0x31}),
      Vector({'clk': 1}, {'occupancy': 2}),
      Vector(
          {'clk': 0, 'take': 1}, {'validOut': 1, 'tagOut': 1, 'dataOut': 0x31}),
      Vector({'clk': 1}, {'validOut': 0, 'occupancy': 1}),
      Vector({'clk': 0, 'selectEnable': 1},
          {'validOut': 1, 'tagOut': 2, 'dataOut': 0x42}),
      Vector({'clk': 1}, {'validOut': 0, 'occupancy': 0}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });
}
