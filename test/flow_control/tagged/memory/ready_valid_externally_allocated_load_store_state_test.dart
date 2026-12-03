// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_externally_allocated_load_store_state_test.dart
// Tests for Ready Valid Externally Allocated Load Store State.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('stores externally assigned load and store identities', () async {
    final fixture = _ExternalLsqStateFixture();
    await fixture.start();

    await fixture.allocate(isStore: false, tag: 2, memorySequence: 5);
    expect(fixture.dut.occupiedLoads.value.toInt(), 0x4);
    expect(fixture.dut.loadEntries[2].memorySequence.value.toInt(), 5);
    expect(fixture.dut.loadEntries[2].destinationTag.value.toInt(), 9);

    await fixture.allocate(isStore: true, tag: 1, memorySequence: 6);
    expect(fixture.dut.occupiedStores.value.toInt(), 0x2);
    expect(fixture.dut.storeEntries[1].data.value.toInt(), 0x11223344);
    expect(fixture.dut.storeEntries[1].committed.value, LogicValue.zero);

    fixture.storeCommit
      ..valid.inject(1)
      ..data.tag.inject(1);
    await fixture.clk.nextPosedge;
    fixture.storeCommit.valid.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.dut.storeEntries[1].committed.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('merges late updates and cancels state after quiesce', () async {
    final fixture = _ExternalLsqStateFixture();
    await fixture.start();
    await fixture.allocate(
      isStore: false,
      tag: 0,
      memorySequence: 3,
      addressValid: false,
    );

    fixture.loadAddressUpdate
      ..valid.inject(1)
      ..data.tag.inject(0)
      ..data.data.address.inject(0x180)
      ..data.data.byteEnable.inject(0xf);
    fixture.loadExecutionUpdate
      ..valid.inject(1)
      ..data.tag.inject(0)
      ..data.data.inject(3);
    await fixture.clk.nextPosedge;
    fixture.loadAddressUpdate.valid.inject(0);
    fixture.loadExecutionUpdate.valid.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.dut.loadEntries[0].address.value.toInt(), 0x180);
    expect(fixture.dut.loadEntries[0].executed.value, LogicValue.one);
    expect(fixture.dut.loadEntries[0].waitingForMiss.value, LogicValue.one);

    fixture.quiesce.inject(1);
    fixture.loadCancellationMask
      ..valid.inject(1)
      ..data.inject(1);
    await fixture.clk.nextPosedge;
    fixture.loadCancellationMask.valid.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.dut.occupiedLoads.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('diagnoses occupied allocations and invalid mutations', () async {
    final fixture = _ExternalLsqStateFixture();
    await fixture.start();
    await fixture.allocate(isStore: true, tag: 0, memorySequence: 1);

    fixture.driveAllocation(isStore: true, tag: 0, memorySequence: 2);
    await fixture.clk.nextNegedge;
    expect(fixture.dut.invalidAllocation.value, LogicValue.one);
    fixture.allocation.valid.inject(0);

    fixture.loadRelease
      ..valid.inject(1)
      ..data.tag.inject(3);
    await Simulator.tick();
    expect(fixture.dut.invalidMutation.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('releases and reuses the same external identity in one cycle', () async {
    final fixture = _ExternalLsqStateFixture();
    await fixture.start();
    await fixture.allocate(isStore: false, tag: 1, memorySequence: 1);

    fixture.loadRelease
      ..valid.inject(1)
      ..data.tag.inject(1);
    fixture.driveAllocation(isStore: false, tag: 1, memorySequence: 7);
    await fixture.clk.nextNegedge;
    expect(fixture.dut.invalidAllocation.value, LogicValue.zero);
    await fixture.clk.nextPosedge;
    fixture.loadRelease.valid.inject(0);
    fixture.allocation.valid.inject(0);
    await fixture.clk.nextNegedge;

    expect(fixture.dut.occupiedLoads.value.toInt(), 0x2);
    expect(fixture.dut.loadEntries[1].memorySequence.value.toInt(), 7);
    await Simulator.endSimulation();
  });
}

class _ExternalLsqStateFixture {
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final quiesce = Logic();
  late final ReadyAndValidInterface<AllocatedMemoryOperation<Logic>> allocation;
  final loadAddressUpdate = ReadyAndValidInterface(
    Tagged(
      MemoryAccess(addressWidth: 16, byteCount: 4),
      tagWidth: 2,
    ),
  );
  final storeAddressUpdate = ReadyAndValidInterface(
    Tagged(
      MemoryAccess(addressWidth: 16, byteCount: 4),
      tagWidth: 2,
    ),
  );
  final storeDataUpdate = ReadyAndValidInterface(
    Tagged(Logic(width: 32), tagWidth: 2),
  );
  final loadExecutionUpdate = ReadyAndValidInterface(
    Tagged(Logic(width: 2), tagWidth: 2),
  );
  final loadRelease = ReadyAndValidInterface(TagRelease(tagWidth: 2));
  final storeCommit = ReadyAndValidInterface(TagRelease(tagWidth: 2));
  final storeRelease = ReadyAndValidInterface(TagRelease(tagWidth: 2));
  final loadCancellationMask = ReadyAndValidInterface(Logic(width: 4));
  final storeCancellationMask = ReadyAndValidInterface(Logic(width: 4));
  late final ReadyValidExternallyAllocatedLoadStoreState<Logic> dut;

  _ExternalLsqStateFixture() {
    allocation = ReadyAndValidInterface(
      AllocatedMemoryOperation(
        MemoryQueueRequest(
          Logic(name: 'metadata', width: 8),
          dataWidth: 32,
          addressWidth: 16,
          byteCount: 4,
          destinationTagWidth: 4,
        ),
        queueTagWidth: 2,
        sequenceWidth: 4,
      ),
    );
    dut = ReadyValidExternallyAllocatedLoadStoreState(
      clk: clk,
      reset: reset,
      quiesce: quiesce,
      allocation: allocation,
      loadAddressUpdate: loadAddressUpdate,
      storeAddressUpdate: storeAddressUpdate,
      storeDataUpdate: storeDataUpdate,
      loadExecutionUpdate: loadExecutionUpdate,
      loadRelease: loadRelease,
      storeCommit: storeCommit,
      storeRelease: storeRelease,
      loadCancellationMask: loadCancellationMask,
      storeCancellationMask: storeCancellationMask,
      loadCount: 4,
      storeCount: 4,
    );
  }

  Future<void> start() async {
    await dut.build();
    reset.inject(1);
    quiesce.inject(0);
    for (final interface in [
      allocation,
      loadAddressUpdate,
      storeAddressUpdate,
      storeDataUpdate,
      loadExecutionUpdate,
      loadRelease,
      storeCommit,
      storeRelease,
      loadCancellationMask,
      storeCancellationMask,
    ]) {
      interface
        ..valid.inject(0)
        ..data.inject(0);
    }
    Simulator.setMaxSimTime(1000);
    unawaited(Simulator.run());
    await clk.nextPosedge;
    reset.inject(0);
  }

  Future<void> allocate({
    required bool isStore,
    required int tag,
    required int memorySequence,
    bool addressValid = true,
  }) async {
    driveAllocation(
      isStore: isStore,
      tag: tag,
      memorySequence: memorySequence,
      addressValid: addressValid,
    );
    await clk.nextPosedge;
    allocation.valid.inject(0);
    await clk.nextNegedge;
  }

  void driveAllocation({
    required bool isStore,
    required int tag,
    required int memorySequence,
    bool addressValid = true,
  }) {
    allocation.data.inject(0);
    allocation.data.request.isStore.inject(isStore ? 1 : 0);
    allocation.data.request.metadata.inject(0xa5);
    allocation.data.request.data.inject(0x11223344);
    allocation.data.request.access.address.inject(0x100);
    allocation.data.request.access.byteEnable.inject(0xf);
    allocation.data.request.destinationTag.inject(9);
    allocation.data.request.addressValid.inject(addressValid ? 1 : 0);
    allocation.data.request.dataValid.inject(isStore ? 1 : 0);
    allocation.data.queueTag.inject(tag);
    allocation.data.memorySequence.inject(memorySequence);
    allocation.data.queueSequence.inject(memorySequence);
    allocation.valid.inject(1);
  }
}
