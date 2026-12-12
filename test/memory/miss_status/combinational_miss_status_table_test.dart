// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// combinational_miss_status_table_test.dart
// Tests associative miss merging and explicit miss lifecycle state.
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

  test('merges equal lines and retains issue and completion state', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final acquire = ReadyAndValidInterface<MissStatusEntry<Logic>>(
        MissStatusEntry(Logic(name: 'metadata', width: 8),
            lineAddressWidth: 8, transactionTagWidth: 2, mergeCountWidth: 2));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final issue = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final complete =
        ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final lookupLineAddress = Logic(width: 8);
    final dut = CombinationalMissStatusTable(
        clk: clk,
        reset: reset,
        acquire: acquire,
        release: release,
        issue: issue,
        complete: complete,
        lookupLineAddress: lookupLineAddress,
        capacity: 3,
        maximumMerges: 3);
    await dut.build();
    final systemVerilog = dut.dumpSystemVerilog();
    expect(
        systemVerilog,
        contains(RegExp(
            r'\bReferenceCountedAssociativeTable_\w+\s+line_table\s*\(')));
    unawaited(Simulator.run());

    reset.inject(1);
    acquire.valid.inject(0);
    acquire.data.metadata.inject(0);
    acquire.data.lineAddress.inject(0);
    acquire.data.transactionTag.inject(0);
    acquire.data.mergeCount.inject(0);
    acquire.data.issued.inject(0);
    acquire.data.completed.inject(0);
    release.valid.inject(0);
    release.data.tag.inject(0);
    issue.valid.inject(0);
    issue.data.tag.inject(0);
    complete.valid.inject(0);
    complete.data.tag.inject(0);
    lookupLineAddress.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    acquire.valid.inject(1);
    acquire.data.metadata.inject(0x5a);
    acquire.data.lineAddress.inject(0x40);
    acquire.data.transactionTag.inject(2);
    await Simulator.tick();
    expect(acquire.ready.value, LogicValue.one);
    expect(dut.acquiredExisting.value, LogicValue.zero);
    expect(dut.acquiredIndex.value.toInt(), 0);
    await clk.nextPosedge;

    acquire.data.metadata.inject(0xa5);
    acquire.data.transactionTag.inject(3);
    await Simulator.tick();
    expect(acquire.ready.value, LogicValue.one);
    expect(dut.acquiredExisting.value, LogicValue.one);
    expect(dut.acquiredIndex.value.toInt(), 0);
    await clk.nextPosedge;
    acquire.valid.inject(0);

    issue.valid.inject(1);
    issue.data.tag.inject(0);
    complete.valid.inject(1);
    complete.data.tag.inject(0);
    await clk.nextPosedge;
    issue.valid.inject(0);
    complete.valid.inject(0);
    lookupLineAddress.inject(0x40);
    await clk.nextNegedge;
    expect(dut.lookupHit.value, LogicValue.one);
    expect(dut.lookupMergeCount.value.toInt(), 2);
    expect(dut.lookupState.metadata.value.toInt(), 0x5a);
    expect(dut.lookupState.transactionTag.value.toInt(), 2);
    expect(dut.lookupState.issued.value, LogicValue.one);
    expect(dut.lookupState.completed.value, LogicValue.one);

    for (var reference = 0; reference < 2; reference++) {
      release.valid.inject(1);
      release.data.tag.inject(0);
      await Simulator.tick();
      expect(release.ready.value, LogicValue.one);
      await clk.nextPosedge;
      release.valid.inject(0);
      await clk.nextNegedge;
    }
    expect(dut.lookupHit.value, LogicValue.zero);
    expect(dut.allocatedCount.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('reports merge overflow without accepting another reference', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final acquire = ReadyAndValidInterface<MissStatusEntry<Logic>>(
        MissStatusEntry(Logic(name: 'metadata', width: 4),
            lineAddressWidth: 8, transactionTagWidth: 1, mergeCountWidth: 1));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 1));
    final issue = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 1));
    final complete =
        ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 1));
    final dut = CombinationalMissStatusTable(
        clk: clk,
        reset: reset,
        acquire: acquire,
        release: release,
        issue: issue,
        complete: complete,
        lookupLineAddress: Logic(width: 8),
        capacity: 2,
        maximumMerges: 1);
    await dut.build();
    unawaited(Simulator.run());

    reset.inject(1);
    acquire.valid.inject(0);
    acquire.data.inject(0);
    release.valid.inject(0);
    release.data.tag.inject(0);
    issue.valid.inject(0);
    issue.data.tag.inject(0);
    complete.valid.inject(0);
    complete.data.tag.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    acquire.valid.inject(1);
    acquire.data.lineAddress.inject(0x20);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(acquire.ready.value, LogicValue.zero);
    expect(dut.mergeOverflow.value, LogicValue.one);
    await Simulator.endSimulation();
  });
}
