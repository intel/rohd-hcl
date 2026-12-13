// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_conservative_load_store_queue_test.dart
// Tests stateful conservative load/store ordering and recovery.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('blocks a load until every older store address resolves', () async {
    final fixture = _ConservativeLsqFixture();
    await fixture.buildAndReset();

    final store = await fixture.allocateStore(
        address: 0, addressValid: false, data: 0x55667788);
    final load = await fixture.allocateLoad(address: 0x100);
    expect(store.memorySequence, 0);
    expect(load.memorySequence, 1);
    expect(store.queueTag, 0);
    expect(load.queueTag, 0,
        reason: 'Load and store queue tags occupy independent spaces.');
    expect(fixture.dut.unresolvedOlderStoreLoads.value[load.queueTag],
        LogicValue.one);
    expect(fixture.loadIssue.valid.value, LogicValue.zero);

    await fixture.updateStoreAddress(store.queueTag, address: 0x200);
    await fixture.waitForLoadIssue();
    expect(fixture.loadIssue.data.tag.value.toInt(), load.queueTag);
    expect(fixture.loadIssue.data.data.forwarded.value, LogicValue.zero);
    expect(fixture.loadIssue.data.data.entry.memorySequence.value.toInt(), 1);
    await fixture.acceptLoadIssue();
    expect(
        fixture.dut.loadEntries[load.queueTag].executed.value, LogicValue.one);
    expect(fixture.dut.loadEntries[load.queueTag].waitingForMiss.value,
        LogicValue.one);

    await Simulator.tick();
    expect(fixture.storeDrain.valid.value, LogicValue.zero,
        reason: 'An uncommitted store must not become externally visible.');
    await fixture.commitStore(store.queueTag);
    await fixture.waitForStoreDrain();
    expect(fixture.storeDrain.data.tag.value.toInt(), store.queueTag);
    expect(fixture.storeDrain.data.data.address.value.toInt(), 0x200);
    expect(fixture.storeDrain.data.data.draining.value, LogicValue.one);
    expect(fixture.dut.storeEntries[store.queueTag].draining.value,
        LogicValue.one);
    await fixture.acceptStoreDrain();
    await fixture.releaseLoad(load.queueTag);
    expect(fixture.dut.storeOccupancy.value.toInt(), 0);
    expect(fixture.dut.loadOccupancy.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('forwards full coverage and stalls partial overlap', () async {
    final fixture = _ConservativeLsqFixture();
    await fixture.buildAndReset();

    final store = await fixture.allocateStore(
        address: 0x120, byteEnable: 0x3, addressValid: true, data: 0x5eadbeef);
    final forwardedLoad =
        await fixture.allocateLoad(address: 0x120, byteEnable: 0x3);
    await fixture.waitForLoadIssue();
    expect(fixture.loadIssue.data.tag.value.toInt(), forwardedLoad.queueTag);
    expect(fixture.loadIssue.data.data.forwarded.value, LogicValue.one);
    expect(fixture.loadIssue.data.data.data.value.toInt(), 0x5eadbeef);
    await fixture.acceptLoadIssue();
    await fixture.releaseLoad(forwardedLoad.queueTag);

    final partialLoad = await fixture.allocateLoad(address: 0x120);
    for (var cycle = 0; cycle < 3; cycle++) {
      await fixture.clk.nextPosedge;
      await fixture.clk.nextNegedge;
    }
    expect(fixture.dut.partialOverlapLoads.value[partialLoad.queueTag],
        LogicValue.one);
    expect(fixture.loadIssue.valid.value, LogicValue.zero);

    await fixture.commitStore(store.queueTag);
    await fixture.waitForStoreDrain();
    await fixture.acceptStoreDrain();
    await fixture.waitForLoadIssue();
    expect(fixture.loadIssue.data.tag.value.toInt(), partialLoad.queueTag);
    expect(fixture.loadIssue.data.data.forwarded.value, LogicValue.zero,
        reason: 'After the older store drains, memory supplies the load.');
    await Simulator.endSimulation();
  });

  test('quiesces before atomically canceling load and store slots', () async {
    final fixture = _ConservativeLsqFixture();
    await fixture.buildAndReset();

    final store = await fixture.allocateStore(
        address: 0, addressValid: false, data: 0x11);
    final load = await fixture.allocateLoad(address: 0x80);
    fixture.quiesce.inject(1);
    await Simulator.tick();
    expect(fixture.dut.quiesced.value, LogicValue.one);

    fixture.loadCancellationMask
      ..valid.inject(1)
      ..data.inject((1 << load.queueTag) | 0x4);
    fixture.storeCancellationMask
      ..valid.inject(1)
      ..data.inject((1 << store.queueTag) | 0x2);
    await Simulator.tick();
    expect(fixture.loadCancellationMask.ready.value, LogicValue.one);
    expect(fixture.storeCancellationMask.ready.value, LogicValue.one);
    expect(fixture.dut.cancelInactiveLoads.value.toInt(), 0x4);
    expect(fixture.dut.cancelInactiveStores.value.toInt(), 0x2);
    await fixture.clk.nextPosedge;
    fixture.loadCancellationMask.valid.inject(0);
    fixture.storeCancellationMask.valid.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.dut.occupiedLoads.value.toInt(), 0);
    expect(fixture.dut.occupiedStores.value.toInt(), 0);
    expect(fixture.loadIssue.valid.value, LogicValue.zero);
    expect(fixture.storeDrain.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('drains stores in memory order despite younger-first commit', () async {
    final fixture = _ConservativeLsqFixture();
    await fixture.buildAndReset();

    final older = await fixture.allocateStore(
        address: 0x100, addressValid: true, data: 0x11);
    final younger = await fixture.allocateStore(
        address: 0x104, addressValid: true, data: 0x22);
    await fixture.commitStore(younger.queueTag);
    for (var cycle = 0; cycle < 3; cycle++) {
      await fixture.clk.nextPosedge;
      await fixture.clk.nextNegedge;
    }
    expect(fixture.storeDrain.valid.value, LogicValue.zero,
        reason: 'A committed younger store cannot bypass the oldest store.');

    await fixture.commitStore(older.queueTag);
    await fixture.waitForStoreDrain();
    expect(fixture.storeDrain.data.tag.value.toInt(), older.queueTag);
    await fixture.acceptStoreDrain();
    await fixture.waitForStoreDrain();
    expect(fixture.storeDrain.data.tag.value.toInt(), younger.queueTag);
    await fixture.acceptStoreDrain();
    expect(fixture.dut.storeOccupancy.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('waits for forwarding data and retains the selected value', () async {
    final fixture = _ConservativeLsqFixture();
    await fixture.buildAndReset();

    final store = await fixture.allocateStore(
        address: 0x140, addressValid: true, data: 0, dataValid: false);
    final load = await fixture.allocateLoad(address: 0x140);
    await Simulator.tick();
    expect(fixture.dut.forwardingDataWaitLoads.value[load.queueTag],
        LogicValue.one);
    expect(fixture.loadIssue.valid.value, LogicValue.zero);

    await fixture.updateStoreData(store.queueTag, 0x12345678);
    await fixture.waitForLoadIssue();
    expect(fixture.loadIssue.data.data.data.value.toInt(), 0x12345678);
    await fixture.updateStoreData(store.queueTag, 0x07654321);
    expect(fixture.loadIssue.data.data.data.value.toInt(), 0x12345678,
        reason: 'A stalled irrevocable load issue must remain stable.');
    await Simulator.endSimulation();
  });

  test('holds recovery cancellation until a retained issue drains', () async {
    final fixture = _ConservativeLsqFixture();
    await fixture.buildAndReset();

    final load = await fixture.allocateLoad(address: 0x180);
    await fixture.waitForLoadIssue();
    fixture.quiesce.inject(1);
    fixture.loadCancellationMask
      ..valid.inject(1)
      ..data.inject(1 << load.queueTag);
    await Simulator.tick();
    expect(fixture.dut.quiesced.value, LogicValue.zero);
    expect(fixture.loadCancellationMask.ready.value, LogicValue.zero);

    await fixture.acceptLoadIssue();
    await Simulator.tick();
    expect(fixture.dut.quiesced.value, LogicValue.one);
    expect(fixture.loadCancellationMask.ready.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    fixture.loadCancellationMask.valid.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.dut.occupiedLoads.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('retains allocation identity and drains it before recovery', () async {
    final fixture = _ConservativeLsqFixture();
    await fixture.buildAndReset();

    fixture.allocation.ready.inject(0);
    fixture.request.valid.inject(1);
    fixture.request.data.metadata.inject(0x31);
    fixture.request.data.isStore.inject(0);
    fixture.request.data.access.address.inject(0x1a0);
    fixture.request.data.access.byteEnable.inject(0xf);
    fixture.request.data.destinationTag.inject(3);
    fixture.request.data.addressValid.inject(1);
    fixture.request.data.dataValid.inject(0);
    await Simulator.tick();
    expect(fixture.request.ready.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    fixture.request.valid.inject(0);
    fixture.request.data.inject(0);
    await fixture.clk.nextNegedge;

    expect(fixture.allocation.valid.value, LogicValue.one);
    expect(fixture.allocation.data.queueTag.value.toInt(), 0);
    expect(fixture.allocation.data.memorySequence.value.toInt(), 0);
    expect(fixture.allocation.data.request.access.address.value.toInt(), 0x1a0);
    expect(fixture.allocation.data.request.destinationTag.value.toInt(), 3);

    fixture.quiesce.inject(1);
    fixture.loadCancellationMask
      ..valid.inject(1)
      ..data.inject(1);
    await Simulator.tick();
    expect(fixture.dut.quiesced.value, LogicValue.zero);
    expect(fixture.loadCancellationMask.ready.value, LogicValue.zero);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    expect(fixture.allocation.data.request.access.address.value.toInt(), 0x1a0,
        reason: 'The stalled allocation notification must remain stable.');

    fixture.allocation.ready.inject(1);
    await fixture.clk.nextPosedge;
    fixture.allocation.ready.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.dut.quiesced.value, LogicValue.one);
    expect(fixture.loadCancellationMask.ready.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    fixture.loadCancellationMask.valid.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.dut.occupiedLoads.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('composes reusable allocation and memory-order policies', () async {
    final fixture = _ConservativeLsqFixture();
    await fixture.dut.build();

    final systemVerilog = fixture.dut.dumpSystemVerilog();
    expect(systemVerilog,
        contains('module ReadyValidConservativeLoadStoreQueue_'));
    expect('module ReadyValidMultiIndexPool_'.allMatches(systemVerilog),
        hasLength(2));
    expect(systemVerilog, contains('module OlderStoreMaskTracker_'));
    expect(systemVerilog, contains('module MemoryAddressMatcher_'));
    expect(systemVerilog, contains('module StoreForwardSelector_'));
    expect(systemVerilog, contains('module WrappingAgeSelector_'));
  });
}

class _AllocationIdentity {
  final int queueTag;
  final int memorySequence;

  const _AllocationIdentity(this.queueTag, this.memorySequence);
}

class _ConservativeLsqFixture {
  static const loadCount = 3;
  static const storeCount = 3;
  static const sequenceWidth = 4;
  static const addressWidth = 12;
  static const byteCount = 4;
  static const dataWidth = 32;
  static const destinationTagWidth = 4;
  static const metadataWidth = 8;
  static const loadTagWidth = 2;
  static const storeTagWidth = 2;

  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final quiesce = Logic();
  late final ReadyAndValidInterface<MemoryQueueRequest<Logic>> request;
  late final ReadyAndValidInterface<AllocatedMemoryOperation<Logic>> allocation;
  late final ReadyAndValidInterface<Tagged<MemoryAccess>> loadAddressUpdate;
  late final ReadyAndValidInterface<Tagged<MemoryAccess>> storeAddressUpdate;
  late final ReadyAndValidInterface<Tagged<Logic>> storeDataUpdate;
  late final ReadyAndValidInterface<TagRelease> loadRelease;
  late final ReadyAndValidInterface<TagRelease> storeCommit;
  late final ReadyAndValidInterface<Logic> loadCancellationMask;
  late final ReadyAndValidInterface<Logic> storeCancellationMask;
  late final ReadyAndValidInterface<Tagged<ConservativeLoadIssue<Logic>>>
      loadIssue;
  late final ReadyAndValidInterface<Tagged<StoreQueueEntry<Logic>>> storeDrain;
  late final ReadyValidConservativeLoadStoreQueue<Logic> dut;

  _ConservativeLsqFixture() {
    request = ReadyAndValidInterface(MemoryQueueRequest(
        Logic(name: 'requestMetadata', width: metadataWidth),
        dataWidth: dataWidth,
        addressWidth: addressWidth,
        byteCount: byteCount,
        destinationTagWidth: destinationTagWidth));
    allocation = ReadyAndValidInterface(AllocatedMemoryOperation(
        MemoryQueueRequest(
            Logic(name: 'allocatedMetadata', width: metadataWidth),
            dataWidth: dataWidth,
            addressWidth: addressWidth,
            byteCount: byteCount,
            destinationTagWidth: destinationTagWidth),
        queueTagWidth: 2,
        sequenceWidth: sequenceWidth));
    loadAddressUpdate = ReadyAndValidInterface(Tagged(
        MemoryAccess(addressWidth: addressWidth, byteCount: byteCount),
        tagWidth: loadTagWidth));
    storeAddressUpdate = ReadyAndValidInterface(Tagged(
        MemoryAccess(addressWidth: addressWidth, byteCount: byteCount),
        tagWidth: storeTagWidth));
    storeDataUpdate = ReadyAndValidInterface(Tagged(
        Logic(name: 'storeData', width: dataWidth),
        tagWidth: storeTagWidth));
    loadRelease = ReadyAndValidInterface(TagRelease(tagWidth: loadTagWidth));
    storeCommit = ReadyAndValidInterface(TagRelease(tagWidth: storeTagWidth));
    loadCancellationMask = ReadyAndValidInterface(Logic(width: loadCount));
    storeCancellationMask = ReadyAndValidInterface(Logic(width: storeCount));
    loadIssue = ReadyAndValidInterface(Tagged(
        ConservativeLoadIssue(
            LoadQueueEntry(
                Logic(name: 'issuedLoadMetadata', width: metadataWidth),
                addressWidth: addressWidth,
                byteCount: byteCount,
                memorySequenceWidth: sequenceWidth,
                loadSequenceWidth: sequenceWidth,
                destinationTagWidth: destinationTagWidth),
            dataWidth: dataWidth),
        tagWidth: loadTagWidth));
    storeDrain = ReadyAndValidInterface(Tagged(
        StoreQueueEntry(
            Logic(name: 'drainedStoreMetadata', width: metadataWidth),
            dataWidth: dataWidth,
            addressWidth: addressWidth,
            byteCount: byteCount,
            memorySequenceWidth: sequenceWidth,
            storeSequenceWidth: sequenceWidth),
        tagWidth: storeTagWidth));
    dut = ReadyValidConservativeLoadStoreQueue(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        request: request,
        allocation: allocation,
        loadAddressUpdate: loadAddressUpdate,
        storeAddressUpdate: storeAddressUpdate,
        storeDataUpdate: storeDataUpdate,
        loadRelease: loadRelease,
        storeCommit: storeCommit,
        loadCancellationMask: loadCancellationMask,
        storeCancellationMask: storeCancellationMask,
        loadIssue: loadIssue,
        storeDrain: storeDrain,
        loadCount: loadCount,
        storeCount: storeCount,
        sequenceWidth: sequenceWidth);
  }

  Future<void> buildAndReset() async {
    await dut.build();
    unawaited(Simulator.run());
    reset.inject(1);
    quiesce.inject(0);
    request.valid.inject(0);
    request.data.inject(0);
    allocation.ready.inject(1);
    loadAddressUpdate.valid.inject(0);
    loadAddressUpdate.data.inject(0);
    storeAddressUpdate.valid.inject(0);
    storeAddressUpdate.data.inject(0);
    storeDataUpdate.valid.inject(0);
    storeDataUpdate.data.inject(0);
    loadRelease.valid.inject(0);
    loadRelease.data.inject(0);
    storeCommit.valid.inject(0);
    storeCommit.data.inject(0);
    loadCancellationMask.valid.inject(0);
    loadCancellationMask.data.inject(0);
    storeCancellationMask.valid.inject(0);
    storeCancellationMask.data.inject(0);
    loadIssue.ready.inject(0);
    storeDrain.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    await clk.nextNegedge;
  }

  Future<_AllocationIdentity> allocateLoad(
          {required int address,
          int byteEnable = 0xf,
          bool addressValid = true,
          int destinationTag = 1}) =>
      _allocate(
          isStore: false,
          address: address,
          byteEnable: byteEnable,
          addressValid: addressValid,
          destinationTag: destinationTag,
          data: 0,
          dataValid: false);

  Future<_AllocationIdentity> allocateStore(
          {required int address,
          required bool addressValid,
          required int data,
          int byteEnable = 0xf,
          bool dataValid = true}) =>
      _allocate(
          isStore: true,
          address: address,
          byteEnable: byteEnable,
          addressValid: addressValid,
          destinationTag: 0,
          data: data,
          dataValid: dataValid);

  Future<_AllocationIdentity> _allocate(
      {required bool isStore,
      required int address,
      required int byteEnable,
      required bool addressValid,
      required int destinationTag,
      required int data,
      required bool dataValid}) async {
    await clk.nextNegedge;
    request.valid.inject(1);
    request.data.metadata.inject(isStore ? 0x51 : 0x31);
    request.data.isStore.inject(isStore ? 1 : 0);
    request.data.data.inject(data);
    request.data.access.address.inject(address);
    request.data.access.byteEnable.inject(byteEnable);
    request.data.destinationTag.inject(destinationTag);
    request.data.addressValid.inject(addressValid ? 1 : 0);
    request.data.dataValid.inject(dataValid ? 1 : 0);
    await Simulator.tick();
    expect(request.ready.value, LogicValue.one);
    await clk.nextPosedge;
    request.valid.inject(0);
    await clk.nextNegedge;
    expect(allocation.valid.value, LogicValue.one);
    final identity = _AllocationIdentity(allocation.data.queueTag.value.toInt(),
        allocation.data.memorySequence.value.toInt());
    await clk.nextPosedge;
    await clk.nextNegedge;
    return identity;
  }

  Future<void> updateStoreAddress(int tag,
      {required int address, int byteEnable = 0xf}) async {
    storeAddressUpdate.valid.inject(1);
    storeAddressUpdate.data.tag.inject(tag);
    storeAddressUpdate.data.data.address.inject(address);
    storeAddressUpdate.data.data.byteEnable.inject(byteEnable);
    await clk.nextPosedge;
    storeAddressUpdate.valid.inject(0);
    await clk.nextNegedge;
  }

  Future<void> updateStoreData(int tag, int data) async {
    storeDataUpdate.valid.inject(1);
    storeDataUpdate.data.tag.inject(tag);
    storeDataUpdate.data.data.inject(data);
    await clk.nextPosedge;
    storeDataUpdate.valid.inject(0);
    await clk.nextNegedge;
  }

  Future<void> commitStore(int tag) async {
    storeCommit.valid.inject(1);
    storeCommit.data.tag.inject(tag);
    await clk.nextPosedge;
    storeCommit.valid.inject(0);
    await clk.nextNegedge;
  }

  Future<void> releaseLoad(int tag) async {
    loadRelease.valid.inject(1);
    loadRelease.data.tag.inject(tag);
    await clk.nextPosedge;
    loadRelease.valid.inject(0);
    await clk.nextNegedge;
  }

  Future<void> waitForLoadIssue() async {
    for (var cycle = 0; cycle < 12; cycle++) {
      await Simulator.tick();
      if (loadIssue.valid.value == LogicValue.one) {
        return;
      }
      await clk.nextPosedge;
      await clk.nextNegedge;
    }
    fail('A load issue did not become valid.');
  }

  Future<void> acceptLoadIssue() async {
    loadIssue.ready.inject(1);
    await clk.nextPosedge;
    loadIssue.ready.inject(0);
    await clk.nextNegedge;
  }

  Future<void> waitForStoreDrain() async {
    for (var cycle = 0; cycle < 12; cycle++) {
      await Simulator.tick();
      if (storeDrain.valid.value == LogicValue.one) {
        return;
      }
      await clk.nextPosedge;
      await clk.nextNegedge;
    }
    fail('A committed store did not become drainable.');
  }

  Future<void> acceptStoreDrain() async {
    storeDrain.ready.inject(1);
    await clk.nextPosedge;
    storeDrain.ready.inject(0);
    await clk.nextNegedge;
  }
}
