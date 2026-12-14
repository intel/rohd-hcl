// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_associative_memory_test.dart
// Tests scheduled ready/valid associative-memory behavior.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _ScanFixture {
  static const entryCount = 4;
  static const keyWidth = 8;
  static const indexWidth = 2;

  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic(name: 'reset');
  final lookupRequest =
      ReadyValidInterface(AssociativeLookupRequest(keyWidth: keyWidth));
  final updateRequest = ReadyValidInterface(
      AssociativeUpdateRequest(keyWidth: keyWidth, indexWidth: indexWidth));
  final lookupResponse = IrrevocableReadyValidInterface(
      AssociativeLookupResponse(
          indexWidth: indexWidth, entryCount: entryCount));
  late final ReadyValidSynchronousScanAssociativeMemory dut;

  _ScanFixture({
    AssociativeMatchSelection matchSelection =
        AssociativeMatchSelection.lowestIndex,
    AssociativeResultShape resultShape =
        AssociativeResultShape.matchVectorAndSelectedIndex,
    AssociativeMatchMode matchMode = AssociativeMatchMode.exact,
    AssociativeMemoryResetTiming resetTiming =
        AssociativeMemoryResetTiming.synchronous,
  }) {
    dut = ReadyValidSynchronousScanAssociativeMemory(
      clk: clk,
      reset: reset,
      lookupRequest: lookupRequest,
      updateRequest: updateRequest,
      lookupResponse: lookupResponse,
      entryCount: entryCount,
      readLatency: 1,
      matchSelection: matchSelection,
      resultShape: resultShape,
      matchMode: matchMode,
      resetTiming: resetTiming,
    );
  }

  Future<void> start() async {
    await dut.build();
    final simulation = Simulator.run();
    reset.inject(1);
    lookupRequest.valid.inject(0);
    updateRequest.valid.inject(0);
    lookupResponse.ready.inject(1);
    await Future.any([clk.nextPosedge, simulation]);
    await clk.nextNegedge;
    reset.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
  }

  Future<void> update(int index, int key, {bool valid = true}) async {
    updateRequest.data.index.inject(index);
    updateRequest.data.key.inject(key);
    updateRequest.data.entryValid.inject(valid ? 1 : 0);
    updateRequest.valid.inject(1);
    for (var cycle = 0;
        cycle < 3 && updateRequest.ready.value.toInt() != 1;
        cycle++) {
      await clk.nextNegedge;
    }
    expect(updateRequest.ready.value.toInt(), 1,
        reason: 'update was not admitted while the controller was idle');
    await clk.nextPosedge;
    await clk.nextNegedge;
    updateRequest.valid.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
  }

  Future<(int, int, int)> lookup(int key, {bool retire = true}) async {
    lookupRequest.data.key.inject(key);
    lookupRequest.valid.inject(1);
    for (var cycle = 0;
        cycle < 3 && lookupRequest.ready.value.toInt() != 1;
        cycle++) {
      await clk.nextNegedge;
    }
    expect(lookupRequest.ready.value.toInt(), 1,
        reason: 'lookup was not admitted while the controller was idle');
    await clk.nextPosedge;
    lookupRequest.valid.inject(0);

    var cycles = 0;
    while (true) {
      await clk.nextNegedge;
      if (lookupResponse.valid.value.toInt() == 1) {
        final result = (
          lookupResponse.data.hit.value.toInt(),
          lookupResponse.data.index.value.toInt(),
          lookupResponse.data.matchVector.value.toInt(),
        );
        expect(cycles, dut.contract.maximumResponseLatency);
        if (retire) {
          await clk.nextPosedge;
          await clk.nextNegedge;
        }
        return result;
      }
      cycles++;
      expect(cycles, lessThanOrEqualTo(dut.contract.maximumResponseLatency + 1),
          reason: 'lookup response was not presented within its contract');
      await clk.nextPosedge;
    }
  }
}

void main() {
  test('supports asynchronous validity reset timing', () async {
    final fixture =
        _ScanFixture(resetTiming: AssociativeMemoryResetTiming.asynchronous);
    expect(
      fixture.dut.contract.resetTiming,
      AssociativeMemoryResetTiming.asynchronous,
    );
    await fixture.dut.build();
  });

  test('rejects unsupported non-exact scan matching explicitly', () {
    expect(
      () => _ScanFixture(matchMode: AssociativeMatchMode.masked),
      throwsUnsupportedError,
    );
  });

  tearDown(() async {
    await Simulator.reset();
  });

  test('controller binds to an external SRAM without array reset', () async {
    final lookupRequest =
        ReadyValidInterface(AssociativeLookupRequest(keyWidth: 8));
    final updateRequest = ReadyValidInterface(
        AssociativeUpdateRequest(keyWidth: 8, indexWidth: 2));
    final lookupResponse = IrrevocableReadyValidInterface(
        AssociativeLookupResponse(indexWidth: 2, entryCount: 4));
    final dut = ReadyValidSynchronousScanAssociativeMemory(
      clk: Logic(),
      reset: Logic(),
      lookupRequest: lookupRequest,
      updateRequest: updateRequest,
      lookupResponse: lookupResponse,
      entryCount: 4,
      readLatency: 1,
      memoryFunctor: externalSynchronousRamFunctor(
        definitionName: 'scheduled_cam_sram',
        supportedReadUnderWrite: const {SynchronousRamReadUnderWrite.readFirst},
        maximumEntryCount: 4,
        maximumReadLatency: 1,
      ),
    );

    await dut.build();

    expect(dut.memoryBinding.contract.resetBehavior,
        SynchronousMemoryResetBehavior.none);
    expect(dut.memoryBinding.contract.implementationKind,
        SynchronousMemoryImplementationKind.external);
    expect(dut.contract.backingIdentity, 'scheduled_cam_sram');
    expect(dut.contract.backingImplementationKind,
        SynchronousMemoryImplementationKind.external);
    expect(
        dut.contract.backingResetBehavior, SynchronousMemoryResetBehavior.none);
    expect(dut.dumpSystemVerilog(), contains('scheduled_cam_sram'));
  });

  test('full scan returns matches and preserves an irrevocable response',
      () async {
    final fixture = _ScanFixture();
    await fixture.start();

    expect(fixture.updateRequest.ready.value, LogicValue.one,
        reason: 'update channel should be ready after reset');
    expect(fixture.dut.contract.maximumOutstandingLookups, 1);
    expect(fixture.dut.contract.responsesInOrder, isTrue);
    expect(fixture.dut.contract.updateAdmission,
        ScheduledAssociativeUpdateAdmission.whenIdleUpdatePriority);
    expect(fixture.dut.memoryBinding.contract.readLatency, 1);

    await fixture.update(1, 0x2a);
    await fixture.update(3, 0x2a);

    fixture.lookupResponse.ready.inject(0);
    final response = await fixture.lookup(0x2a, retire: false);
    expect(response, (1, 1, 0xa));
    expect(fixture.lookupRequest.ready.value.toInt(), 0);
    expect(fixture.updateRequest.ready.value.toInt(), 0);

    for (var cycle = 0; cycle < 3; cycle++) {
      await fixture.clk.nextPosedge;
      await fixture.clk.nextNegedge;
      expect(
        (
          fixture.lookupResponse.valid.value.toInt(),
          fixture.lookupResponse.data.hit.value.toInt(),
          fixture.lookupResponse.data.index.value.toInt(),
          fixture.lookupResponse.data.matchVector.value.toInt(),
        ),
        (1, 1, 1, 0xa),
      );
    }

    fixture.lookupResponse.ready.inject(1);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    expect(fixture.lookupResponse.valid.value.toInt(), 0);

    await fixture.update(1, 0x2a, valid: false);
    expect(await fixture.lookup(0x2a), (1, 3, 0x8));
    expect(await fixture.lookup(0x55), (0, 0, 0));
    await Simulator.endSimulation();
  });

  test('highest-index selection and selected-only result are explicit',
      () async {
    final fixture = _ScanFixture(
      matchSelection: AssociativeMatchSelection.highestIndex,
      resultShape: AssociativeResultShape.selectedIndex,
    );
    await fixture.start();
    await fixture.update(0, 0x33);
    await fixture.update(2, 0x33);

    expect(await fixture.lookup(0x33), (1, 2, 0));
    await Simulator.endSimulation();
  });

  test('idle update has priority over a simultaneous lookup', () async {
    final fixture = _ScanFixture();
    await fixture.start();

    fixture.updateRequest.data.index.inject(2);
    fixture.updateRequest.data.key.inject(0x44);
    fixture.updateRequest.data.entryValid.inject(1);
    fixture.updateRequest.valid.inject(1);
    fixture.lookupRequest.data.key.inject(0x44);
    fixture.lookupRequest.valid.inject(1);

    await fixture.clk.nextNegedge;
    expect(fixture.updateRequest.ready.value.toInt(), 1);
    expect(fixture.lookupRequest.ready.value.toInt(), 0);
    fixture.updateRequest.valid.inject(0);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    expect(fixture.lookupRequest.ready.value.toInt(), 0);
    fixture.lookupRequest.valid.inject(0);

    while (fixture.lookupResponse.valid.value.toInt() == 0) {
      await fixture.clk.nextNegedge;
      if (fixture.lookupResponse.valid.value.toInt() == 0) {
        await fixture.clk.nextPosedge;
      }
    }
    expect((
      fixture.lookupResponse.data.hit.value.toInt(),
      fixture.lookupResponse.data.index.value.toInt(),
    ), (
      1,
      2
    ));
    await Simulator.endSimulation();
  });
}
