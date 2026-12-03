// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_load_store_issue_boundary_test.dart
// Tests for Ready Valid Load Store Issue Boundary.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('retains a load and delivers its state update atomically', () async {
    final fixture = _IssueBoundaryFixture();
    await fixture.start();
    fixture.selectedLoadValid.inject(1);
    fixture.selectedLoadTag.inject(2);
    fixture.selectedLoad
      ..inject(0)
      ..data.inject(0x12345678)
      ..forwarded.inject(0);
    fixture.loadIssue.ready.inject(0);
    fixture.loadExecutionUpdate.ready.inject(1);
    await fixture.clk.nextPosedge;
    fixture.selectedLoadValid.inject(0);
    fixture.selectedLoad.data.inject(0xaaaaaaaa);
    await fixture.clk.nextNegedge;

    expect(fixture.loadIssue.valid.value, LogicValue.zero);
    expect(fixture.loadExecutionUpdate.valid.value, LogicValue.zero,
        reason: 'Neither fork output may transfer until both are ready.');

    await fixture.clk.nextPosedge;
    fixture.loadIssue.ready.inject(1);
    await fixture.clk.nextNegedge;
    expect(fixture.loadIssue.valid.value, LogicValue.one);
    expect(fixture.loadIssue.data.tag.value.toInt(), 2);
    expect(fixture.loadIssue.data.data.data.value.toInt(), 0x12345678);
    expect(fixture.loadExecutionUpdate.valid.value, LogicValue.one);
    expect(fixture.loadExecutionUpdate.data.tag.value.toInt(), 2);
    expect(fixture.loadExecutionUpdate.data.data.value.toInt(), 3,
        reason: 'A cache-issued load is executed and waiting for miss.');
    await Simulator.endSimulation();
  });

  test('atomically couples store drain and queue release', () async {
    final fixture = _IssueBoundaryFixture();
    await fixture.start();
    fixture.selectedStoreValid.inject(1);
    fixture.selectedStoreTag.inject(1);
    fixture.selectedStore
      ..inject(0)
      ..data.inject(0x55)
      ..committed.inject(1);
    fixture.storeDrain.ready.inject(1);
    fixture.storeRelease.ready.inject(0);
    await fixture.clk.nextPosedge;
    fixture.selectedStoreValid.inject(0);
    await fixture.clk.nextNegedge;

    expect(fixture.storeDrain.valid.value, LogicValue.zero);
    expect(fixture.storeRelease.valid.value, LogicValue.zero);
    await fixture.clk.nextPosedge;
    fixture.storeRelease.ready.inject(1);
    await fixture.clk.nextNegedge;
    expect(fixture.storeDrain.valid.value, LogicValue.one);
    expect(fixture.storeDrain.data.tag.value.toInt(), 1);
    expect(fixture.storeRelease.valid.value, LogicValue.one);
    expect(fixture.storeRelease.data.tag.value.toInt(), 1);
    await Simulator.endSimulation();
  });

  test('reports quiesced only after retained transactions drain', () async {
    final fixture = _IssueBoundaryFixture();
    await fixture.start();
    fixture.selectedLoadValid.inject(1);
    await fixture.clk.nextPosedge;
    fixture.selectedLoadValid.inject(0);
    fixture.quiesce.inject(1);
    await fixture.clk.nextNegedge;
    expect(fixture.dut.quiesced.value, LogicValue.zero);

    fixture.loadIssue.ready.inject(1);
    fixture.loadExecutionUpdate.ready.inject(1);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    expect(fixture.dut.quiesced.value, LogicValue.one);
    await Simulator.endSimulation();
  });
}

class _IssueBoundaryFixture {
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final quiesce = Logic();
  final selectedLoadValid = Logic();
  final selectedLoadTag = Logic(width: 2);
  late final ConservativeLoadIssue<Logic> selectedLoad;
  final selectedStoreValid = Logic();
  final selectedStoreTag = Logic(width: 2);
  late final StoreQueueEntry<Logic> selectedStore;
  late final ReadyThenValidInterface<Tagged<ConservativeLoadIssue<Logic>>>
      loadIssue;
  final loadExecutionUpdate = ReadyThenValidInterface(
    Tagged(Logic(width: 2), tagWidth: 2),
  );
  late final ReadyThenValidInterface<Tagged<StoreQueueEntry<Logic>>> storeDrain;
  final storeRelease = ReadyThenValidInterface(TagRelease(tagWidth: 2));
  late final ReadyValidLoadStoreIssueBoundary<Logic> dut;

  _IssueBoundaryFixture() {
    final loadEntry = LoadQueueEntry(
      Logic(width: 4),
      addressWidth: 16,
      byteCount: 4,
      memorySequenceWidth: 4,
      loadSequenceWidth: 4,
      destinationTagWidth: 4,
    );
    selectedLoad = ConservativeLoadIssue(loadEntry, dataWidth: 32);
    selectedStore = StoreQueueEntry(
      Logic(width: 4),
      dataWidth: 32,
      addressWidth: 16,
      byteCount: 4,
      memorySequenceWidth: 4,
      storeSequenceWidth: 4,
    );
    loadIssue = ReadyThenValidInterface(
      Tagged(selectedLoad.clone(), tagWidth: 2),
    );
    storeDrain = ReadyThenValidInterface(
      Tagged(selectedStore.clone(), tagWidth: 2),
    );
    dut = ReadyValidLoadStoreIssueBoundary(
      clk: clk,
      reset: reset,
      quiesce: quiesce,
      selectedLoadValid: selectedLoadValid,
      selectedLoadTag: selectedLoadTag,
      selectedLoad: selectedLoad,
      selectedStoreValid: selectedStoreValid,
      selectedStoreTag: selectedStoreTag,
      selectedStore: selectedStore,
      loadIssue: loadIssue,
      loadExecutionUpdate: loadExecutionUpdate,
      storeDrain: storeDrain,
      storeRelease: storeRelease,
    );
  }

  Future<void> start() async {
    await dut.build();
    reset.inject(1);
    quiesce.inject(0);
    selectedLoadValid.inject(0);
    selectedLoadTag.inject(0);
    selectedLoad.inject(0);
    selectedStoreValid.inject(0);
    selectedStoreTag.inject(0);
    selectedStore.inject(0);
    loadIssue.ready.inject(0);
    loadExecutionUpdate.ready.inject(0);
    storeDrain.ready.inject(0);
    storeRelease.ready.inject(0);
    Simulator.setMaxSimTime(1000);
    unawaited(Simulator.run());
    await clk.nextPosedge;
    reset.inject(0);
  }
}
