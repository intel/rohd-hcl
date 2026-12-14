// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// scheduled_associative_memory_test.dart
// Tests the protocol-neutral SRAM scan associative-memory core.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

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
  final update = Logic(name: 'update');
  final lookup = Logic(name: 'lookup');
  final consumeResponse = Logic(name: 'consumeResponse');
  final updateRequest =
      AssociativeUpdateRequest(keyWidth: keyWidth, indexWidth: indexWidth);
  final lookupRequest = AssociativeLookupRequest(keyWidth: keyWidth);
  late final SynchronousScanAssociativeMemory dut;

  _ScanFixture({
    AssociativeMatchSelection matchSelection =
        AssociativeMatchSelection.lowestIndex,
    AssociativeResultShape resultShape =
        AssociativeResultShape.matchVectorAndSelectedIndex,
    AssociativeMatchMode matchMode = AssociativeMatchMode.exact,
    AssociativeMemoryResetTiming resetTiming =
        AssociativeMemoryResetTiming.synchronous,
  }) {
    dut = SynchronousScanAssociativeMemory(
      clk: clk,
      reset: reset,
      update: update,
      updateRequest: updateRequest,
      lookup: lookup,
      lookupRequest: lookupRequest,
      consumeResponse: StaticOrRuntimeParameter.runtime(consumeResponse,
          name: 'consumeResponse'),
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
    unawaited(Simulator.run());
    reset.inject(1);
    update.inject(0);
    lookup.inject(0);
    consumeResponse.inject(1);
    await clk.nextPosedge;
    await clk.nextNegedge;
    reset.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
  }

  /// Lets offers injected at this timestamp propagate before sampling.
  Future<void> settle() async {
    final settled = Completer<void>();
    Simulator.registerAction(Simulator.time + 1, settled.complete);
    await settled.future;
  }

  Future<void> write(int index, int key, {bool valid = true}) async {
    updateRequest.index.inject(index);
    updateRequest.key.inject(key);
    updateRequest.entryValid.inject(valid ? 1 : 0);
    update.inject(1);
    await settle();
    expect(dut.canUpdate.value, LogicValue.one,
        reason: 'update was not admitted while the core was idle');
    expect(dut.updateAccepted.value, LogicValue.one);
    await clk.nextPosedge;
    await clk.nextNegedge;
    update.inject(0);
  }

  Future<(int, int, int)> search(int key, {bool retire = true}) async {
    lookupRequest.key.inject(key);
    lookup.inject(1);
    await settle();
    expect(dut.lookupAccepted.value, LogicValue.one,
        reason: 'lookup was not admitted while the core was idle');
    await clk.nextPosedge;
    lookup.inject(0);

    var cycles = 0;
    while (true) {
      await clk.nextNegedge;
      if (dut.responseValid.value == LogicValue.one) {
        final result = (
          dut.response.hit.value.toInt(),
          dut.response.index.value.toInt(),
          dut.response.matchVector.value.toInt(),
        );
        expect(cycles, dut.contract.maximumResponseLatency);
        if (retire) {
          await clk.nextPosedge;
          await clk.nextNegedge;
        }
        return result;
      }
      cycles++;
      expect(cycles, lessThanOrEqualTo(dut.contract.maximumResponseLatency),
          reason: 'lookup response was not presented within its contract');
      await clk.nextPosedge;
    }
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('supports asynchronous validity reset timing', () async {
    final fixture =
        _ScanFixture(resetTiming: AssociativeMemoryResetTiming.asynchronous);
    expect(fixture.dut.contract.resetTiming,
        AssociativeMemoryResetTiming.asynchronous);
    await fixture.dut.build();
  });

  test('rejects unsupported non-exact scan matching explicitly', () {
    expect(
      () => _ScanFixture(matchMode: AssociativeMatchMode.masked),
      throwsUnsupportedError,
    );
  });

  test('rejects an update shape that does not match the lookup', () {
    expect(
      () => SynchronousScanAssociativeMemory(
        clk: Logic(),
        reset: Logic(),
        update: Logic(),
        updateRequest: AssociativeUpdateRequest(keyWidth: 4, indexWidth: 2),
        lookup: Logic(),
        lookupRequest: AssociativeLookupRequest(keyWidth: 8),
        consumeResponse:
            StaticOrRuntimeParameter.runtime(Logic(), name: 'consumeResponse'),
        entryCount: 4,
        readLatency: 1,
      ),
      throwsArgumentError,
    );
  });

  test('binds to an external SRAM without array reset', () async {
    final dut = SynchronousScanAssociativeMemory(
      clk: Logic(),
      reset: Logic(),
      update: Logic(),
      updateRequest: AssociativeUpdateRequest(keyWidth: 8, indexWidth: 2),
      lookup: Logic(),
      lookupRequest: AssociativeLookupRequest(keyWidth: 8),
      consumeResponse:
          StaticOrRuntimeParameter.runtime(Logic(), name: 'consumeResponse'),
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

  test('full scan returns matches and holds an unconsumed response', () async {
    final fixture = _ScanFixture();
    await fixture.start();

    expect(fixture.dut.canUpdate.value, LogicValue.one);
    expect(fixture.dut.contract.maximumOutstandingLookups, 1);
    expect(fixture.dut.contract.responsesInOrder, isTrue);
    expect(fixture.dut.contract.updateAdmission,
        ScheduledAssociativeUpdateAdmission.whenIdleUpdatePriority);
    expect(fixture.dut.memoryBinding.contract.readLatency, 1);

    await fixture.write(1, 0x2a);
    await fixture.write(3, 0x2a);

    fixture.consumeResponse.inject(0);
    expect(await fixture.search(0x2a, retire: false), (1, 1, 0xa));
    expect(fixture.dut.canLookup.value, LogicValue.zero);
    expect(fixture.dut.canUpdate.value, LogicValue.zero);

    for (var cycle = 0; cycle < 3; cycle++) {
      await fixture.clk.nextPosedge;
      await fixture.clk.nextNegedge;
      expect(
        (
          fixture.dut.responseValid.value.toInt(),
          fixture.dut.response.hit.value.toInt(),
          fixture.dut.response.index.value.toInt(),
          fixture.dut.response.matchVector.value.toInt(),
        ),
        (1, 1, 1, 0xa),
      );
    }

    fixture.consumeResponse.inject(1);
    await fixture.settle();
    expect(fixture.dut.canUpdate.value, LogicValue.one,
        reason: 'a retiring response frees admission in the same cycle');
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    expect(fixture.dut.responseValid.value, LogicValue.zero);

    await fixture.write(1, 0x2a, valid: false);
    expect(await fixture.search(0x2a), (1, 3, 0x8));
    expect(await fixture.search(0x55), (0, 0, 0));
    await Simulator.endSimulation();
  });

  test('highest-index selection and selected-only result are explicit',
      () async {
    final fixture = _ScanFixture(
      matchSelection: AssociativeMatchSelection.highestIndex,
      resultShape: AssociativeResultShape.selectedIndex,
    );
    await fixture.start();
    await fixture.write(0, 0x33);
    await fixture.write(2, 0x33);

    expect(await fixture.search(0x33), (1, 2, 0));
    await Simulator.endSimulation();
  });

  test('an idle update has priority over a simultaneous lookup', () async {
    final fixture = _ScanFixture();
    await fixture.start();

    fixture.updateRequest.index.inject(2);
    fixture.updateRequest.key.inject(0x44);
    fixture.updateRequest.entryValid.inject(1);
    fixture.update.inject(1);
    fixture.lookupRequest.key.inject(0x44);
    fixture.lookup.inject(1);

    await fixture.settle();
    expect(fixture.dut.updateAccepted.value, LogicValue.one);
    expect(fixture.dut.canLookup.value, LogicValue.zero);
    expect(fixture.dut.lookupAccepted.value, LogicValue.zero);
    await fixture.clk.nextPosedge;
    fixture.update.inject(0);
    await fixture.settle();
    expect(fixture.dut.lookupAccepted.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    fixture.lookup.inject(0);

    while (fixture.dut.responseValid.value != LogicValue.one) {
      await fixture.clk.nextPosedge;
      await fixture.clk.nextNegedge;
    }
    expect(
      (
        fixture.dut.response.hit.value.toInt(),
        fixture.dut.response.index.value.toInt(),
      ),
      (1, 2),
    );
    await Simulator.endSimulation();
  });
}
