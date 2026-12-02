// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_associative_invalidator_test.dart
// Tests mask-driven associative invalidation sequencing.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _InvalidatorFixture {
  static const entryCount = 4;

  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final request = ReadyValidInterface(
      AssociativeInvalidationRequest(entryCount: entryCount));
  final updates = IrrevocableReadyValidInterface(
      AssociativeUpdateRequest(keyWidth: 8, indexWidth: 2));
  final completion = IrrevocableReadyValidInterface(Logic());
  late final ReadyValidAssociativeInvalidator dut;

  _InvalidatorFixture() {
    dut = ReadyValidAssociativeInvalidator(
      clk: clk,
      reset: reset,
      request: request,
      updates: updates,
      completion: completion,
      entryCount: entryCount,
      keyWidth: 8,
    );
  }

  Future<void> start() async {
    await dut.build();
    final simulation = Simulator.run();
    reset.inject(1);
    request.valid.inject(0);
    updates.ready.inject(0);
    completion.ready.inject(0);
    await Future.any([clk.nextPosedge, simulation]);
    await clk.nextNegedge;
    reset.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
  }

  Future<void> sendMask(int mask) async {
    request.data.entryMask.inject(mask);
    request.data.invalidateAll.inject(0);
    request.valid.inject(1);
    expect(request.ready.value.toInt(), 1);
    await clk.nextPosedge;
    await clk.nextNegedge;
    request.valid.inject(0);
  }

  Future<void> sendAll() async {
    request.data.entryMask.inject(0);
    request.data.invalidateAll.inject(1);
    request.valid.inject(1);
    expect(request.ready.value.toInt(), 1);
    await clk.nextPosedge;
    await clk.nextNegedge;
    request.valid.inject(0);
  }
}

void main() {
  tearDown(() async {
    await Simulator.endSimulation();
    await Simulator.reset();
  });

  test('mask entries become ordered irrevocable invalidations', () async {
    final fixture = _InvalidatorFixture();
    await fixture.start();
    await fixture.sendMask(0xa);
    expect(
      fixture.dut.completionMode,
      AssociativeBulkOperationCompletion.afterAllUpdates,
    );

    expect(fixture.dut.busy.value.toInt(), 1);
    expect(fixture.updates.valid.value.toInt(), 1);
    expect(fixture.updates.data.index.value.toInt(), 1);
    expect(fixture.updates.data.key.value.toInt(), 0);
    expect(fixture.updates.data.entryValid.value.toInt(), 0);

    for (var cycle = 0; cycle < 2; cycle++) {
      await fixture.clk.nextPosedge;
      await fixture.clk.nextNegedge;
      expect(fixture.updates.valid.value.toInt(), 1);
      expect(fixture.updates.data.index.value.toInt(), 1);
    }

    fixture.updates.ready.inject(1);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    expect(fixture.updates.valid.value.toInt(), 1);
    expect(fixture.updates.data.index.value.toInt(), 3);

    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    expect(fixture.updates.valid.value.toInt(), 0);
    expect(fixture.completion.valid.value.toInt(), 1);
    expect(fixture.request.ready.value.toInt(), 0);

    expect(fixture.dut.busy.value.toInt(), 0);
    expect(fixture.completion.data.value.toInt(), 1);

    fixture.completion.ready.inject(1);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    expect(fixture.completion.valid.value.toInt(), 0);
    expect(fixture.request.ready.value.toInt(), 1);
  });

  test('invalidate-all emits every entry in index order', () async {
    final fixture = _InvalidatorFixture();
    await fixture.start();
    await fixture.sendAll();

    fixture.updates.ready.inject(1);
    final indexes = <int>[];
    for (var cycle = 0;
        cycle < 8 && fixture.dut.busy.value.toInt() == 1;
        cycle++) {
      if (fixture.updates.valid.value.toInt() == 1) {
        indexes.add(fixture.updates.data.index.value.toInt());
      }
      await fixture.clk.nextPosedge;
      await fixture.clk.nextNegedge;
    }
    expect(indexes, [0, 1, 2, 3]);
  });

  test('empty mask completes without issuing an update', () async {
    final fixture = _InvalidatorFixture();
    await fixture.start();
    await fixture.sendMask(0);

    expect(fixture.dut.busy.value.toInt(), 0);
    expect(fixture.updates.valid.value.toInt(), 0);
    expect(fixture.completion.valid.value.toInt(), 1);
  });
}
