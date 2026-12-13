// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// order_window_model_test.dart
// Tests behavioral backing for rewindable order storage.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('model-backed order window matches flop storage', () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(0);
    final flush = Logic()..put(0);
    final enqueueValid = Logic()..put(0);
    final count = Logic(width: 2)..put(0);
    final payload = List.generate(2, (_) => Logic(width: 8)..put(0));
    final retireValid = Logic()..put(0);
    final retireCount = Logic(width: 3)..put(0);
    final rewindValid = Logic()..put(0);
    final rewindTag = Logic(width: 2)..put(0);
    final rewindAge = Logic(width: 4)..put(0);

    ReadyValidRewindableOrderWindow<Logic> build(RegisterFileFunctor? storage) {
      final enqueue = IrrevocableReadyValidInterface(CompactedLanes(
          TypedLogicArray<Logic, LogicValue>(
              [2], ({name}) => Logic(name: name, width: 8)),
          countWidth: 2));
      enqueue.valid <= enqueueValid;
      enqueue.data.validCount <= count;
      enqueue.data.consumedMask <= Const(0, width: 2);
      for (var lane = 0; lane < 2; lane++) {
        enqueue.data.lanes.arrayElements[lane] <= payload[lane];
      }
      final retire = ReadyAndValidInterface(Logic(width: 3));
      retire.valid <= retireValid;
      retire.data <= retireCount;
      final rewind =
          ReadyAndValidInterface(OrderedTag(tagWidth: 2, ageWidth: 4));
      rewind.valid <= rewindValid;
      rewind.data.tag <= rewindTag;
      rewind.data.age <= rewindAge;
      return ReadyValidRewindableOrderWindow(
        clk: clk,
        reset: reset,
        flush: flush,
        enqueue: enqueue,
        retire: retire,
        rewind: rewind,
        capacity: 4,
        sequenceWidth: 4,
        storageImplementation: storage,
      );
    }

    final flop = build(null);
    final model = build(registerFileModelFunctor);
    await flop.build();
    await model.build();
    void compare(int cycle, String phase) {
      expect(model.headWindow.value, flop.headWindow.value,
          reason: '$cycle $phase head window');
      expect(model.tailCheckpoint.value, flop.tailCheckpoint.value,
          reason: '$cycle $phase tail checkpoint');
      expect(model.occupancy.value, flop.occupancy.value);
      expect(model.availableCount.value, flop.availableCount.value);
      expect(model.enqueue.ready.value, flop.enqueue.ready.value);
      expect(model.retire.ready.value, flop.retire.ready.value);
      expect(model.rewind.ready.value, flop.rewind.ready.value);
      expect(model.invalidEnqueueCount.value, flop.invalidEnqueueCount.value);
      expect(model.invalidRetireCount.value, flop.invalidRetireCount.value);
      expect(model.invalidRewind.value, flop.invalidRewind.value);
    }

    final random = Random(1977);
    for (var cycle = 0; cycle < 100; cycle++) {
      final time = 2 + cycle * 5;
      Simulator.registerAction(time, () {
        reset.put(cycle == 0 || cycle == 70 ? 1 : 0);
        flush
            .put(cycle > 75 && cycle % 9 == 0 ? LogicValue.x : LogicValue.zero);
        enqueueValid.put(random.nextBool() ? 1 : 0);
        count.put(random.nextInt(4));
        for (final lane in payload) {
          lane.put(random.nextInt(256));
        }
        retireValid.put(random.nextBool() ? 1 : 0);
        retireCount.put(random.nextInt(5));
        rewindValid.put(cycle % 9 == 0 ? 1 : 0);
        rewindTag.put(random.nextInt(4));
        rewindAge.put(random.nextInt(16));
      });
      Simulator.registerAction(time + 1, () {
        compare(cycle, 'before');
        clk.put(1);
      });
      Simulator.registerAction(time + 2, () {
        compare(cycle, 'after');
        clk.put(0);
      });
    }
    await Simulator.run();
  });
}
