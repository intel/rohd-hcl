// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// store_set_predictor_test.dart
// Tests for Store Set Predictor.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/memory/store_set_predictor.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('predicts a dependency and ignores a stale store release', () async {
    final fixture = _StoreSetFixture();
    await fixture.buildAndReset();

    await fixture.assign(instruction: 2, setId: 1);
    await fixture.update(setId: 1, storeTag: 5);
    fixture.lookup.inject(2);
    await Simulator.tick();
    expect(fixture.predictor.lookupSetValid.value, LogicValue.one);
    expect(fixture.predictor.lookupSetId.value.toInt(), 1);
    expect(fixture.predictor.dependencyValid.value, LogicValue.one);
    expect(fixture.predictor.dependencyStoreTag.value.toInt(), 5);

    fixture.release.data.setId.inject(1);
    fixture.release.data.storeTag.inject(4);
    fixture.release.valid.inject(1);
    await Simulator.tick();
    expect(fixture.predictor.lastStoreReleaseMismatch.value, LogicValue.one);
    expect(fixture.predictor.dependencyValid.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    fixture.release.valid.inject(0);
    await Simulator.tick();
    expect(fixture.predictor.dependencyStoreTag.value.toInt(), 5,
        reason: 'An older store cannot clear the youngest dependency.');

    fixture.release.data.storeTag.inject(5);
    fixture.release.valid.inject(1);
    await Simulator.tick();
    expect(fixture.predictor.dependencyValid.value, LogicValue.zero);
    await fixture.clk.nextPosedge;
    fixture.release.valid.inject(0);
    await Simulator.tick();
    expect(fixture.predictor.dependencyValid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('bypasses assignment and youngest-store update to lookup', () async {
    final fixture = _StoreSetFixture();
    await fixture.buildAndReset();

    fixture.lookup.inject(3);
    fixture.assignment.data.instruction.inject(3);
    fixture.assignment.data.setId.inject(2);
    fixture.assignment.data.invalidate.inject(0);
    fixture.assignment.valid.inject(1);
    fixture.updateStream.data.setId.inject(2);
    fixture.updateStream.data.storeTag.inject(9);
    fixture.updateStream.valid.inject(1);
    await Simulator.tick();

    expect(fixture.predictor.lookupSetValid.value, LogicValue.one);
    expect(fixture.predictor.lookupSetId.value.toInt(), 2);
    expect(fixture.predictor.dependencyValid.value, LogicValue.one);
    expect(fixture.predictor.dependencyStoreTag.value.toInt(), 9);
    await Simulator.endSimulation();
  });
}

class _StoreSetFixture {
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final lookup = Logic(width: 3);
  final assignment = ReadyAndValidInterface(
      StoreSetAssignment(instructionWidth: 3, setIdWidth: 2));
  final updateStream = ReadyAndValidInterface(
      StoreSetLastStore(setIdWidth: 2, storeTagWidth: 4));
  final release = ReadyAndValidInterface(
      StoreSetLastStore(setIdWidth: 2, storeTagWidth: 4));
  late final StoreSetPredictor predictor;

  _StoreSetFixture() {
    predictor = StoreSetPredictor(
      clk: clk,
      reset: reset,
      lookupInstruction: lookup,
      assignment: assignment,
      lastStoreUpdate: updateStream,
      lastStoreRelease: release,
      instructionCount: 6,
      setCount: 3,
    );
  }

  Future<void> buildAndReset() async {
    await predictor.build();
    unawaited(Simulator.run());
    reset.inject(1);
    lookup.inject(0);
    assignment.valid.inject(0);
    assignment.data.instruction.inject(0);
    assignment.data.setId.inject(0);
    assignment.data.invalidate.inject(0);
    updateStream.valid.inject(0);
    updateStream.data.setId.inject(0);
    updateStream.data.storeTag.inject(0);
    release.valid.inject(0);
    release.data.setId.inject(0);
    release.data.storeTag.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
  }

  Future<void> assign({required int instruction, required int setId}) async {
    assignment.data.instruction.inject(instruction);
    assignment.data.setId.inject(setId);
    assignment.data.invalidate.inject(0);
    assignment.valid.inject(1);
    await clk.nextPosedge;
    assignment.valid.inject(0);
  }

  Future<void> update({required int setId, required int storeTag}) async {
    updateStream.data.setId.inject(setId);
    updateStream.data.storeTag.inject(storeTag);
    updateStream.valid.inject(1);
    await clk.nextPosedge;
    updateStream.valid.inject(0);
  }
}
