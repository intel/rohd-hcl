// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// miss_status_table_test.dart
// Tests split miss-status control and synchronous metadata storage.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('returns merged miss state after metadata-memory latency', () async {
    const readLatency = 2;
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final acquire = ReadyAndValidInterface<MissStatusEntry<Logic>>(
        MissStatusEntry(Logic(name: 'metadata', width: 8),
            lineAddressWidth: 8, transactionTagWidth: 2, mergeCountWidth: 2));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final issue = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final complete =
        ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final lookupEnable = Logic();
    final lookupLineAddress = Logic(width: 8);
    final dut = MissStatusTable(
      clk: clk,
      reset: reset,
      acquire: acquire,
      release: release,
      issue: issue,
      complete: complete,
      lookupEnable: lookupEnable,
      lookupLineAddress: lookupLineAddress,
      capacity: 3,
      maximumMerges: 3,
      readLatency: readLatency,
    );
    await dut.build();
    unawaited(Simulator.run());

    reset.inject(1);
    acquire.valid.inject(0);
    release.valid.inject(0);
    issue.valid.inject(0);
    complete.valid.inject(0);
    lookupEnable.inject(0);
    lookupLineAddress.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    acquire.valid.inject(1);
    acquire.data.metadata.inject(0x5a);
    acquire.data.lineAddress.inject(0x40);
    acquire.data.transactionTag.inject(2);
    acquire.data.issued.inject(0);
    acquire.data.completed.inject(0);
    await clk.nextPosedge;

    acquire.data.metadata.inject(0xa5);
    acquire.data.transactionTag.inject(3);
    await clk.nextPosedge;
    acquire.valid.inject(0);

    issue.valid.inject(1);
    issue.data.tag.inject(0);
    complete.valid.inject(1);
    complete.data.tag.inject(0);
    await clk.nextPosedge;
    issue.valid.inject(0);
    complete.valid.inject(0);

    lookupEnable.inject(1);
    lookupLineAddress.inject(0x40);
    await clk.nextPosedge;
    lookupEnable.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(dut.lookupResponseValid.value, LogicValue.one);
    expect(dut.lookupHit.value, LogicValue.one);
    expect(dut.lookupIndex.value.toInt(), 0);
    expect(dut.lookupMergeCount.value.toInt(), 2);
    expect(dut.lookupState.metadata.value.toInt(), 0x5a,
        reason: 'a merge must retain the first owner metadata');
    expect(dut.lookupState.transactionTag.value.toInt(), 2);
    expect(dut.lookupState.issued.value, LogicValue.one);
    expect(dut.lookupState.completed.value, LogicValue.one);
    expect(dut.allocatedTags.value.toInt(), 0x1);
    expect(dut.issuedTags.value.toInt(), 0x1);
    expect(dut.completedTags.value.toInt(), 0x1);

    for (var reference = 0; reference < 2; reference++) {
      release.valid.inject(1);
      release.data.tag.inject(0);
      await clk.nextPosedge;
      release.valid.inject(0);
      await clk.nextNegedge;
    }
    lookupEnable.inject(1);
    await clk.nextPosedge;
    lookupEnable.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(dut.lookupResponseValid.value, LogicValue.one);
    expect(dut.lookupHit.value, LogicValue.zero);
    expect(dut.lookupState.metadata.value.toInt(), 0,
        reason: 'reclaimed entries must mask stale metadata memory contents');
    expect(dut.allocatedTags.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('binds metadata payload to an external SRAM', () async {
    final acquire = ReadyAndValidInterface<MissStatusEntry<Logic>>(
        MissStatusEntry(Logic(name: 'metadata', width: 16),
            lineAddressWidth: 12, transactionTagWidth: 3, mergeCountWidth: 2));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final issue = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final complete =
        ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final dut = MissStatusTable(
      clk: Logic(),
      reset: Logic(),
      acquire: acquire,
      release: release,
      issue: issue,
      complete: complete,
      lookupEnable: Logic(),
      lookupLineAddress: Logic(width: 12),
      capacity: 4,
      maximumMerges: 3,
      memoryFunctor: externalSynchronousRamFunctor(
        definitionName: 'mshr_metadata_sram',
        supportedReadUnderWrite: const {SynchronousRamReadUnderWrite.readFirst},
        maximumEntryCount: 4,
        maximumReadLatency: 1,
      ),
    );
    await dut.build();

    expect(dut.memoryBinding.contract.implementationKind,
        SynchronousMemoryImplementationKind.external);
    expect(dut.dumpSystemVerilog(), contains('mshr_metadata_sram'));
  });

  test('selects metadata backing from memory configuration', () async {
    final acquire = ReadyAndValidInterface<MissStatusEntry<Logic>>(
        MissStatusEntry(Logic(name: 'metadata', width: 8),
            lineAddressWidth: 8, transactionTagWidth: 2, mergeCountWidth: 2));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final issue = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final complete =
        ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final dut = MissStatusTable(
      clk: Logic(),
      reset: Logic(),
      acquire: acquire,
      release: release,
      issue: issue,
      complete: complete,
      lookupEnable: Logic(),
      lookupLineAddress: Logic(width: 8),
      capacity: 3,
      maximumMerges: 3,
      memoryConfiguration:
          const MemoryConfiguration(backing: MemoryBacking.flop),
    );
    await dut.build();

    expect(dut.memoryBinding.contract.implementationKind,
        SynchronousMemoryImplementationKind.synthesizable);
  });
}
