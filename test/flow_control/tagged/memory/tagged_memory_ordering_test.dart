// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_memory_ordering_test.dart
// Tests tagged memory-ordering payloads and selection policies.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('memory payloads preserve independent sequence spaces and state', () {
    final load = LoadQueueEntry(Logic(name: 'load_metadata', width: 5),
        addressWidth: 32,
        byteCount: 4,
        memorySequenceWidth: 6,
        loadSequenceWidth: 4,
        destinationTagWidth: 5);
    final store = StoreQueueEntry(Logic(name: 'store_metadata', width: 5),
        dataWidth: 32,
        addressWidth: 32,
        byteCount: 4,
        memorySequenceWidth: 6,
        storeSequenceWidth: 3);
    final miss = MissStatusEntry(Logic(name: 'miss_metadata', width: 5),
        lineAddressWidth: 26, transactionTagWidth: 4, mergeCountWidth: 3);
    final request = MemoryQueueRequest(
        Logic(name: 'request_metadata', width: 5),
        dataWidth: 32,
        addressWidth: 32,
        byteCount: 4,
        destinationTagWidth: 5);
    final allocated = AllocatedMemoryOperation(request.clone(),
        queueTagWidth: 3, sequenceWidth: 6);
    final issue = ConservativeLoadIssue(load.clone(), dataWidth: 32);

    expect(load.memorySequence.width, 6);
    expect(load.loadSequence.width, 4);
    expect(load.destinationTag.width, 5);
    expect(load.waitingForMiss.width, 1);
    expect(store.memorySequence.width, 6);
    expect(store.storeSequence.width, 3);
    expect(store.committed.width, 1);
    expect(store.draining.width, 1);
    expect(miss.lineAddress.width, 26);
    expect(miss.transactionTag.width, 4);
    expect(miss.mergeCount.width, 3);
    expect(request.access.address.width, 32);
    expect(request.access.byteEnable.width, 4);
    expect(request.destinationTag.width, 5);
    expect(allocated.queueTag.width, 3);
    expect(allocated.memorySequence.width, 6);
    expect(allocated.queueSequence.width, 6);
    expect(issue.entry.loadSequence.width, 4);
    expect(issue.data.width, 32);
    expect(load.clone(), isA<LoadQueueEntry<Logic>>());
    expect(store.clone(), isA<StoreQueueEntry<Logic>>());
    expect(miss.clone(), isA<MissStatusEntry<Logic>>());
    expect(request.clone(), isA<MemoryQueueRequest<Logic>>());
    expect(allocated.clone(), isA<AllocatedMemoryOperation<Logic>>());
    expect(issue.clone(), isA<ConservativeLoadIssue<Logic>>());
  });

  test('address matching separates equality overlap and full coverage',
      () async {
    final queryAddress = Logic(width: 12);
    final queryByteEnable = Logic(width: 4);
    final candidateValid = Logic(width: 4);
    final candidateAddresses = List.generate(4, (_) => Logic(width: 12));
    final candidateByteEnables = List.generate(4, (_) => Logic(width: 4));
    final dut = MemoryAddressMatcher(
        queryAddress: queryAddress,
        queryByteEnable: queryByteEnable,
        candidateValid: candidateValid,
        candidateAddresses: candidateAddresses,
        candidateByteEnables: candidateByteEnables);
    await dut.build();
    unawaited(Simulator.run());

    queryAddress.inject(0x120);
    queryByteEnable.inject(0x3);
    candidateValid.inject(0xf);
    for (final (index, address) in candidateAddresses.indexed) {
      address.inject(index == 3 ? 0x124 : 0x120);
    }
    for (final (index, enable) in candidateByteEnables.indexed) {
      enable.inject([0x3, 0x1, 0xc, 0x3][index]);
    }
    await Simulator.tick();
    expect(dut.addressMatches.value.toInt(), 0x7);
    expect(dut.byteOverlaps.value.toInt(), 0x3);
    expect(dut.fullCoverage.value.toInt(), 0x1);
    expect(dut.multipleOverlaps.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('youngest overlapping store determines forwarding or replay', () async {
    final olderStores = Logic(width: 4);
    final addressMatches = Logic(width: 4);
    final byteOverlaps = Logic(width: 4);
    final fullCoverage = Logic(width: 4);
    final sequences = List.generate(4, (_) => Logic(width: 4));
    final dut = StoreForwardSelector(
        olderStores: olderStores,
        addressMatches: addressMatches,
        byteOverlaps: byteOverlaps,
        fullCoverage: fullCoverage,
        storeSequences: sequences,
        maximumLiveEntries: 4);
    await dut.build();
    final systemVerilog = dut.dumpSystemVerilog();
    expect(systemVerilog, contains('overlapping_older_stores'));
    unawaited(Simulator.run());

    olderStores.inject(0x7);
    addressMatches.inject(0x7);
    byteOverlaps.inject(0x7);
    fullCoverage.inject(0x3);
    for (final (index, sequence) in sequences.indexed) {
      sequence.inject([14, 15, 0, 1][index]);
    }
    await Simulator.tick();
    expect(dut.selectedIndex.value.toInt(), 2);
    expect(dut.selectedOneHot.value.toInt(), 0x4);
    expect(dut.forwardValid.value, LogicValue.zero);
    expect(dut.replayRequired.value, LogicValue.one);
    expect(dut.memoryRequired.value, LogicValue.zero);

    fullCoverage.inject(0x7);
    await Simulator.tick();
    expect(dut.forwardValid.value, LogicValue.one);
    expect(dut.replayRequired.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('violation detection selects oldest younger load across rollover',
      () async {
    final storeValid = Logic();
    final storeAddress = Logic(width: 12);
    final storeByteEnable = Logic(width: 4);
    final storeSequence = Logic(width: 4);
    final loadValid = Logic(width: 4);
    final loadExecuted = Logic(width: 4);
    final loadAddressValid = Logic(width: 4);
    final loadAddresses = List.generate(4, (_) => Logic(width: 12));
    final loadByteEnables = List.generate(4, (_) => Logic(width: 4));
    final loadSequences = List.generate(4, (_) => Logic(width: 4));
    final dut = MemoryViolationDetector(
        storeValid: storeValid,
        storeAddress: storeAddress,
        storeByteEnable: storeByteEnable,
        storeSequence: storeSequence,
        loadValid: loadValid,
        loadExecuted: loadExecuted,
        loadAddressValid: loadAddressValid,
        loadAddresses: loadAddresses,
        loadByteEnables: loadByteEnables,
        loadSequences: loadSequences,
        maximumLiveEntries: 6);
    await dut.build();
    unawaited(Simulator.run());

    storeValid.inject(1);
    storeAddress.inject(0x120);
    storeByteEnable.inject(0xf);
    storeSequence.inject(14);
    loadValid.inject(0xf);
    loadExecuted.inject(0xf);
    loadAddressValid.inject(0xf);
    for (final (index, address) in loadAddresses.indexed) {
      address.inject(index == 3 ? 0x124 : 0x120);
    }
    for (final enable in loadByteEnables) {
      enable.inject(0x3);
    }
    for (final (index, sequence) in loadSequences.indexed) {
      sequence.inject([15, 0, 1, 13][index]);
    }
    await Simulator.tick();
    expect(dut.violatingLoads.value.toInt(), 0x7);
    expect(dut.violation.value, LogicValue.one);
    expect(dut.violatingLoadIndex.value.toInt(), 0);
    expect(dut.violatingLoadOneHot.value.toInt(), 0x1);
    await Simulator.endSimulation();
  });

  test('loads capture independently allocated older stores', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final storeAllocation = ReadyAndValidInterface<Logic>(Logic(width: 2));
    final storeRelease =
        ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final loadAllocation = ReadyAndValidInterface<Logic>(Logic(width: 2));
    final loadRelease =
        ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final selectedLoad = Logic(width: 2);
    final dut = OlderStoreMaskTracker(
        clk: clk,
        reset: reset,
        storeAllocation: storeAllocation,
        storeRelease: storeRelease,
        loadAllocation: loadAllocation,
        loadRelease: loadRelease,
        selectedLoad: selectedLoad,
        storeCount: 4,
        loadCount: 3);
    await dut.build();
    unawaited(Simulator.run());

    reset.inject(1);
    storeAllocation.valid.inject(0);
    storeAllocation.data.inject(0);
    storeRelease.valid.inject(0);
    storeRelease.data.tag.inject(0);
    loadAllocation.valid.inject(0);
    loadAllocation.data.inject(0);
    loadRelease.valid.inject(0);
    loadRelease.data.tag.inject(0);
    selectedLoad.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    storeAllocation.valid.inject(1);
    storeAllocation.data.inject(1);
    await clk.nextPosedge;
    storeAllocation.data.inject(3);
    loadAllocation.valid.inject(1);
    loadAllocation.data.inject(2);
    await clk.nextPosedge;
    storeAllocation.valid.inject(0);
    loadAllocation.valid.inject(0);
    selectedLoad.inject(2);
    await clk.nextNegedge;
    expect(dut.activeStores.value.toInt(), 0xa);
    expect(dut.selectedLoadValid.value, LogicValue.one);
    expect(dut.selectedOlderStores.value.toInt(), 0xa);

    storeRelease.valid.inject(1);
    storeRelease.data.tag.inject(1);
    loadAllocation.valid.inject(1);
    loadAllocation.data.inject(0);
    await clk.nextPosedge;
    storeRelease.valid.inject(0);
    loadAllocation.valid.inject(0);
    selectedLoad.inject(0);
    await clk.nextNegedge;
    expect(dut.activeStores.value.toInt(), 0x8);
    expect(dut.selectedOlderStores.value.toInt(), 0x8);
    expect(dut.loadOlderStoreMasks[2].value.toInt(), 0xa);
    await Simulator.endSimulation();
  });

  test('older-store tracking atomically cancels recovery masks', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final storeAllocation = ReadyAndValidInterface<Logic>(Logic(width: 2));
    final storeRelease =
        ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final loadAllocation = ReadyAndValidInterface<Logic>(Logic(width: 2));
    final loadRelease =
        ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final storeCancellationMask = ReadyAndValidInterface(Logic(width: 4));
    final loadCancellationMask = ReadyAndValidInterface(Logic(width: 3));
    final selectedLoad = Logic(width: 2);
    final dut = OlderStoreMaskTracker(
        clk: clk,
        reset: reset,
        storeAllocation: storeAllocation,
        storeRelease: storeRelease,
        loadAllocation: loadAllocation,
        loadRelease: loadRelease,
        storeCancellationMask: storeCancellationMask,
        loadCancellationMask: loadCancellationMask,
        selectedLoad: selectedLoad,
        storeCount: 4,
        loadCount: 3);
    await dut.build();
    unawaited(Simulator.run());

    reset.inject(1);
    storeAllocation.valid.inject(0);
    storeRelease.valid.inject(0);
    loadAllocation.valid.inject(0);
    loadRelease.valid.inject(0);
    storeCancellationMask.valid.inject(0);
    loadCancellationMask.valid.inject(0);
    selectedLoad.inject(2);
    await clk.nextPosedge;
    reset.inject(0);

    storeAllocation
      ..valid.inject(1)
      ..data.inject(1);
    await clk.nextPosedge;
    storeAllocation.data.inject(3);
    loadAllocation
      ..valid.inject(1)
      ..data.inject(2);
    await clk.nextPosedge;
    storeAllocation.valid.inject(0);
    loadAllocation.valid.inject(0);
    storeCancellationMask
      ..valid.inject(1)
      ..data.inject(0x3);
    loadCancellationMask
      ..valid.inject(1)
      ..data.inject(0x5);
    await clk.nextNegedge;
    expect(storeCancellationMask.ready.value, LogicValue.one);
    expect(loadCancellationMask.ready.value, LogicValue.one);
    expect(dut.cancelInactiveStores.value.toInt(), 0x1);
    expect(dut.cancelInactiveLoads.value.toInt(), 0x1);
    await clk.nextPosedge;
    storeCancellationMask.valid.inject(0);
    loadCancellationMask.valid.inject(0);
    await clk.nextNegedge;
    expect(dut.activeStores.value.toInt(), 0x8);
    expect(dut.selectedLoadValid.value, LogicValue.zero);
    expect(dut.loadOlderStoreMasks[2].value.toInt(), 0);
    await Simulator.endSimulation();
  });
}
