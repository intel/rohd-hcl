// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_fifo_id_tracker_test.dart
// Tests duplicate-aware FIFO ID presence tracking.
//
// 2026 October 30
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Harness {
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final popMask = Logic(width: 3);
  late final ReadyAndValidInterface<Tagged<Logic>> upstream;
  late final ReadyValidFifoIdTracker<Logic> tracker;

  _Harness() {
    upstream = ReadyAndValidInterface(
      Tagged(Logic(name: 'payload', width: 8), tagWidth: 2),
    );
    tracker = ReadyValidFifoIdTracker(
      clk: clk,
      reset: reset,
      upstream: upstream,
      popMask: popMask,
      idCount: 4,
      laneCount: 3,
      capacity: 4,
    );
  }

  Future<void> start() async {
    await tracker.build();
    unawaited(Simulator.run());
    reset.inject(1);
    popMask.inject(0);
    upstream
      ..valid.inject(0)
      ..data.tag.inject(0)
      ..data.data.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    await Simulator.tick();
  }

  Future<void> push(int tag, int payload) async {
    while (upstream.ready.value != LogicValue.one) {
      await clk.nextNegedge;
    }
    upstream
      ..valid.inject(1)
      ..data.tag.inject(tag)
      ..data.data.inject(payload);
    await Simulator.tick();
    await clk.nextPosedge;
    upstream.valid.inject(0);
    await Simulator.tick();
  }
}

void main() {
  tearDown(Simulator.reset);

  test('retains presence until the final duplicate ID is popped', () async {
    final harness = _Harness();
    await harness.start();
    try {
      await harness.push(1, 0x11);
      await harness.push(2, 0x22);
      await harness.push(1, 0x13);

      expect(harness.tracker.idPresent.value.toInt(), 0x6);
      expect(
        harness.tracker.head.lanes.arrayElements
            .map((entry) => entry.tag.value.toInt())
            .toList(),
        [1, 2, 1],
      );

      harness.popMask.inject(0x3);
      await harness.clk.nextPosedge;
      harness.popMask.inject(0);
      await Simulator.tick();
      expect(harness.tracker.idPresent.value.toInt(), 0x2);
      expect(harness.tracker.occupancy.value.toInt(), 1);

      harness.popMask.inject(0x1);
      await harness.clk.nextPosedge;
      harness.popMask.inject(0);
      await Simulator.tick();
      expect(harness.tracker.idPresent.value.toInt(), 0);
      expect(harness.tracker.empty.value, LogicValue.one);
    } finally {
      await Simulator.endSimulation();
    }
  });

  test('folds same-cycle pop and replacement for one ID', () async {
    final harness = _Harness();
    await harness.start();
    try {
      await harness.push(3, 0x33);
      expect(harness.tracker.idPresent.value.toInt(), 0x8);

      harness
        ..popMask.inject(0x1)
        ..upstream.valid.inject(1)
        ..upstream.data.tag.inject(3)
        ..upstream.data.data.inject(0x34);
      await harness.clk.nextPosedge;
      harness
        ..popMask.inject(0)
        ..upstream.valid.inject(0);
      await Simulator.tick();

      expect(harness.tracker.idPresent.value.toInt(), 0x8);
      expect(harness.tracker.occupancy.value.toInt(), 1);
      expect(harness.tracker.head.lanes.arrayElements.first.data.value.toInt(),
          0x34);
    } finally {
      await Simulator.endSimulation();
    }
  });

  test('folds three popped IDs and a full-buffer replacement', () async {
    final harness = _Harness();
    await harness.start();
    try {
      await harness.push(0, 0x10);
      await harness.push(1, 0x11);
      await harness.push(1, 0x12);
      await harness.push(2, 0x13);
      expect(harness.tracker.full.value, LogicValue.one);
      expect(harness.tracker.idPresent.value.toInt(), 0x7);

      await harness.clk.nextNegedge;
      harness
        ..popMask.inject(0x7)
        ..upstream.valid.inject(1)
        ..upstream.data.tag.inject(3)
        ..upstream.data.data.inject(0x14);
      await Simulator.tick();
      expect(harness.upstream.ready.value, LogicValue.one);
      expect(harness.tracker.acceptedPopMask.value.toInt(), 0x7);
      await harness.clk.nextPosedge;
      harness
        ..popMask.inject(0)
        ..upstream.valid.inject(0);
      await Simulator.tick();

      expect(harness.tracker.occupancy.value.toInt(), 2);
      expect(harness.tracker.idPresent.value.toInt(), 0xc);
      expect(
        harness.tracker.head.lanes.arrayElements
            .take(2)
            .map((entry) => entry.tag.value.toInt())
            .toList(),
        [2, 3],
      );
    } finally {
      await Simulator.endSimulation();
    }
  });

  test('rejects a partial dense ID space', () {
    expect(
      () => ReadyValidFifoIdTracker(
        clk: Logic(),
        reset: Logic(),
        upstream: ReadyAndValidInterface(
          Tagged(Logic(width: 8), tagWidth: 2),
        ),
        popMask: Logic(width: 2),
        idCount: 3,
        laneCount: 2,
        capacity: 2,
      ),
      throwsArgumentError,
    );
  });
}
