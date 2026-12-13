// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// rename_recovery_test.dart
// Tests rename, checkpoint, recovery-stream, and speculation-tag policies.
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

  test('rejects a default identity map wider than the physical domain', () {
    final update = ReadyAndValidInterface(
        RenameUpdate(logicalTagWidth: 3, physicalTagWidth: 2));
    final recovery = ReadyAndValidInterface(RecoveryEvent(
        Logic(name: 'recoveredMapping', width: 2),
        indexWidth: 3));
    expect(
        () => RenameMap(
            clk: Logic(),
            reset: Logic(),
            updates: [update],
            lookupLogicalTags: [Logic(width: 3)],
            recoveryActive: Logic(),
            recovery: recovery,
            logicalCount: 5),
        throwsArgumentError);
  });

  test('rename lanes bypass in order and recovery excludes normal traffic',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final updates = List.generate(
        2,
        (lane) => ReadyAndValidInterface<RenameUpdate>(RenameUpdate(
            logicalTagWidth: 2, physicalTagWidth: 3, name: 'update_$lane')));
    final lookupTags = List.generate(3, (_) => Logic(width: 2));
    final proposedUpdates = List.generate(2, (_) => Logic());
    final recoveryActive = Logic();
    final recovery = ReadyAndValidInterface<RecoveryEvent<Logic>>(RecoveryEvent(
        Logic(name: 'recovered_mapping', width: 3),
        indexWidth: 2));
    final dut = RenameMap(
        clk: clk,
        reset: reset,
        updates: updates,
        lookupLogicalTags: lookupTags,
        recoveryActive: recoveryActive,
        recovery: recovery,
        logicalCount: 4,
        lookupUpdateCounts: [0, 1, 2],
        proposedUpdateEnables: proposedUpdates);
    await dut.build();
    final systemVerilog = dut.dumpSystemVerilog();
    expect(systemVerilog, contains('rename_map_update_1_accepted'));
    expect(systemVerilog, contains('rename_map_recovery_accepted'));
    unawaited(Simulator.run());

    reset.inject(1);
    recoveryActive.inject(0);
    recovery.valid.inject(0);
    for (final update in updates) {
      update.valid.inject(0);
      update.data.logicalTag.inject(0);
      update.data.physicalTag.inject(0);
    }
    for (final proposed in proposedUpdates) {
      proposed.inject(0);
    }
    for (final tag in lookupTags) {
      tag.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    updates[0].valid.inject(1);
    updates[0].data.logicalTag.inject(1);
    updates[0].data.physicalTag.inject(5);
    updates[1].valid.inject(1);
    updates[1].data.logicalTag.inject(1);
    updates[1].data.physicalTag.inject(6);
    proposedUpdates[0].inject(1);
    proposedUpdates[1].inject(1);
    for (final tag in lookupTags) {
      tag.inject(1);
    }
    await clk.nextNegedge;
    expect(dut.stalePhysicalTags[0].value.toInt(), 1);
    expect(dut.stalePhysicalTags[1].value.toInt(), 5);
    expect(dut.lookupPhysicalTags[0].value.toInt(), 1);
    expect(dut.lookupPhysicalTags[1].value.toInt(), 5);
    expect(dut.lookupPhysicalTags[2].value.toInt(), 6);
    expect(dut.mappings[1].value.toInt(), 1);
    expect(dut.mappingsAfterUpdatePrefixes[0][1].value.toInt(), 1);
    expect(dut.mappingsAfterUpdatePrefixes[1][1].value.toInt(), 5);
    expect(dut.mappingsAfterUpdatePrefixes[2][1].value.toInt(), 6);
    expect(dut.mappingsAfterUpdates[1].value.toInt(), 6);
    await clk.nextPosedge;
    updates[0].valid.inject(0);
    updates[1].valid.inject(0);
    proposedUpdates[0].inject(0);
    proposedUpdates[1].inject(0);
    await clk.nextNegedge;
    expect(dut.mappings[1].value.toInt(), 6);

    updates[0].data.physicalTag.inject(4);
    proposedUpdates[0].inject(1);
    await Simulator.tick();
    expect(dut.lookupPhysicalTags[0].value.toInt(), 6);
    expect(dut.lookupPhysicalTags[1].value.toInt(), 4);
    expect(dut.mappingsAfterUpdatePrefixes[1][1].value.toInt(), 4);
    await clk.nextPosedge;
    proposedUpdates[0].inject(0);
    await clk.nextNegedge;
    expect(dut.mappings[1].value.toInt(), 6,
        reason: 'Proposed bypass must not mutate registered state.');

    recoveryActive.inject(1);
    updates[0].valid.inject(1);
    proposedUpdates[0].inject(1);
    updates[0].data.logicalTag.inject(1);
    updates[0].data.physicalTag.inject(7);
    recovery.valid.inject(1);
    recovery.data.index.inject(1);
    recovery.data.data.inject(3);
    recovery.data.finalEntry.inject(0);
    recovery.data.writeEnable.inject(1);
    await clk.nextNegedge;
    expect(updates[0].ready.value, LogicValue.zero);
    expect(recovery.ready.value, LogicValue.one);
    for (final lookup in dut.lookupPhysicalTags) {
      expect(lookup.value.toInt(), 3);
    }
    expect(dut.mappingsAfterUpdates[1].value.toInt(), 3);
    await clk.nextPosedge;
    recovery.valid.inject(0);
    updates[0].valid.inject(0);
    await clk.nextNegedge;
    expect(dut.mappings[1].value.toInt(), 3);
    await Simulator.endSimulation();
  });

  test('parallel recovery atomically replaces every mapping', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final update = ReadyAndValidInterface(
        RenameUpdate(logicalTagWidth: 2, physicalTagWidth: 3, name: 'update'));
    final lookupTags = List.generate(4, (_) => Logic(width: 2));
    final recoveryActive = Logic();
    final recovery = ReadyAndValidInterface<RecoveryEvent<Logic>>(RecoveryEvent(
        Logic(name: 'recovered_mapping', width: 3),
        indexWidth: 2));
    final parallelRestore =
        ReadyAndValidInterface<TypedLogicArray<Logic, LogicValue>>(
            TypedLogicArray<Logic, LogicValue>(
                [4], ({name}) => Logic(name: name, width: 3),
                name: 'restored_mappings'));
    final dut = RenameMap(
        clk: clk,
        reset: reset,
        updates: [update],
        lookupLogicalTags: lookupTags,
        recoveryActive: recoveryActive,
        recovery: recovery,
        parallelRestore: parallelRestore,
        logicalCount: 4);
    await dut.build();
    unawaited(Simulator.run());

    reset.inject(1);
    recoveryActive.inject(0);
    update.valid.inject(0);
    update.data.logicalTag.inject(0);
    update.data.physicalTag.inject(0);
    recovery.valid.inject(0);
    recovery.data.index.inject(0);
    recovery.data.data.inject(0);
    recovery.data.finalEntry.inject(0);
    recovery.data.writeEnable.inject(0);
    parallelRestore.valid.inject(0);
    for (final (logical, lookup) in lookupTags.indexed) {
      lookup.inject(logical);
      parallelRestore.data.arrayElements[logical].inject(7 - logical);
    }
    await clk.nextPosedge;
    reset.inject(0);

    recoveryActive.inject(1);
    update.valid.inject(1);
    update.data.logicalTag.inject(2);
    update.data.physicalTag.inject(0);
    recovery.valid.inject(1);
    recovery.data.index.inject(1);
    recovery.data.data.inject(0);
    recovery.data.writeEnable.inject(1);
    parallelRestore.valid.inject(1);
    await clk.nextNegedge;
    expect(update.ready.value, LogicValue.zero);
    expect(recovery.ready.value, LogicValue.zero);
    expect(parallelRestore.ready.value, LogicValue.one);
    expect(dut.conflictingRecovery.value, LogicValue.one);
    expect(dut.lookupPhysicalTags.map((mapping) => mapping.value.toInt()),
        [7, 6, 5, 4]);
    expect(dut.stalePhysicalTags.single.value.toInt(), 2,
        reason: 'Backpressured forward lanes retain pre-recovery stale state.');
    for (final prefix in dut.mappingsAfterUpdatePrefixes) {
      expect(prefix.map((mapping) => mapping.value.toInt()), [7, 6, 5, 4]);
    }

    await clk.nextPosedge;
    update.valid.inject(0);
    recovery.valid.inject(0);
    parallelRestore.valid.inject(0);
    await clk.nextNegedge;
    expect(dut.mappings.map((mapping) => mapping.value.toInt()), [7, 6, 5, 4]);
    expect(dut.conflictingRecovery.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('full snapshots retain nested checkpoint mappings', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final capture = ReadyAndValidInterface<Logic>(Logic());
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 1));
    final invalidate = ReadyAndValidInterface<Logic>(Logic(width: 2));
    final clearEntry =
        ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final liveMappings = List.generate(3, (_) => Logic(width: 3));
    final selectedCheckpoint = Logic();
    final dut = RenameCheckpointBank(
        clk: clk,
        reset: reset,
        capture: capture,
        release: release,
        invalidate: invalidate,
        clearEntries: [clearEntry],
        liveMappings: liveMappings,
        selectedCheckpoint: selectedCheckpoint,
        checkpointCount: 2);
    await dut.build();
    unawaited(Simulator.run());

    reset.inject(1);
    capture.valid.inject(0);
    capture.data.inject(0);
    release.valid.inject(0);
    release.data.tag.inject(0);
    invalidate.valid.inject(0);
    invalidate.data.inject(0);
    clearEntry.valid.inject(0);
    clearEntry.data.tag.inject(0);
    selectedCheckpoint.inject(0);
    for (final (index, mapping) in liveMappings.indexed) {
      mapping.inject(index);
    }
    await clk.nextPosedge;
    reset.inject(0);

    capture.valid.inject(1);
    capture.data.inject(0);
    await clk.nextPosedge;
    for (final (index, mapping) in liveMappings.indexed) {
      mapping.inject(index + 4);
    }
    capture.data.inject(1);
    await clk.nextPosedge;
    capture.valid.inject(0);

    selectedCheckpoint.inject(0);
    await clk.nextNegedge;
    expect(dut.selectedValid.value, LogicValue.one);
    expect(dut.selectedMappings.map((mapping) => mapping.value.toInt()),
        [0, 1, 2]);
    selectedCheckpoint.inject(1);
    await Simulator.tick();
    expect(dut.selectedMappings.map((mapping) => mapping.value.toInt()),
        [4, 5, 6]);

    for (final (index, mapping) in liveMappings.indexed) {
      mapping.inject(index + 1);
    }
    capture.valid.inject(1);
    capture.data.inject(1);
    release.valid.inject(1);
    release.data.tag.inject(1);
    await Simulator.tick();
    expect(dut.overwrite.value, LogicValue.zero);
    await clk.nextPosedge;
    capture.valid.inject(0);
    release.valid.inject(0);
    await clk.nextNegedge;
    expect(dut.selectedValid.value, LogicValue.one);
    expect(dut.selectedMappings.map((mapping) => mapping.value.toInt()),
        [1, 2, 3]);

    invalidate.valid.inject(1);
    invalidate.data.inject(1);
    await clk.nextPosedge;
    invalidate.valid.inject(0);
    selectedCheckpoint.inject(0);
    await clk.nextNegedge;
    expect(dut.selectedValid.value, LogicValue.zero);
    selectedCheckpoint.inject(1);
    await Simulator.tick();
    expect(dut.selectedValid.value, LogicValue.one);
    clearEntry.valid.inject(1);
    clearEntry.data.tag.inject(1);
    await Simulator.tick();
    expect(clearEntry.ready.value, LogicValue.one);
    await clk.nextPosedge;
    clearEntry.valid.inject(0);
    await clk.nextNegedge;
    expect(dut.selectedMappings.map((mapping) => mapping.value.toInt()),
        [1, 0, 3]);

    release.valid.inject(1);
    release.data.tag.inject(1);
    await Simulator.tick();
    await clk.nextPosedge;
    release.valid.inject(0);
    await clk.nextNegedge;
    expect(dut.selectedValid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('captures ordered lane-specific snapshots in one cycle', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final capture0 = ReadyAndValidInterface<Logic>(Logic(width: 2));
    final capture1 = ReadyAndValidInterface<Logic>(Logic(width: 2));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final mappings0 = List.generate(2, (_) => Logic(width: 3));
    final mappings1 = List.generate(2, (_) => Logic(width: 3));
    final selectedCheckpoint = Logic(width: 2);
    final dut = RenameCheckpointBank(
        clk: clk,
        reset: reset,
        capture: capture0,
        release: release,
        liveMappings: mappings0,
        selectedCheckpoint: selectedCheckpoint,
        checkpointCount: 4,
        additionalCaptures: [capture1],
        additionalLiveMappings: [mappings1]);
    await dut.build();
    unawaited(Simulator.run());

    reset.inject(1);
    capture0.valid.inject(0);
    capture1.valid.inject(0);
    release.valid.inject(0);
    selectedCheckpoint.inject(0);
    for (var index = 0; index < 2; index++) {
      mappings0[index].inject(index + 1);
      mappings1[index].inject(index + 5);
    }
    await clk.nextPosedge;
    reset.inject(0);

    capture0
      ..valid.inject(1)
      ..data.inject(0);
    capture1
      ..valid.inject(1)
      ..data.inject(1);
    await clk.nextPosedge;
    capture0.valid.inject(0);
    capture1.valid.inject(0);
    selectedCheckpoint.inject(0);
    await clk.nextNegedge;
    expect(
        dut.selectedMappings.map((mapping) => mapping.value.toInt()), [1, 2]);
    selectedCheckpoint.inject(1);
    await Simulator.tick();
    expect(
        dut.selectedMappings.map((mapping) => mapping.value.toInt()), [5, 6]);

    capture0
      ..valid.inject(1)
      ..data.inject(2);
    capture1
      ..valid.inject(1)
      ..data.inject(2);
    await Simulator.tick();
    expect(dut.overwrite.value, LogicValue.one,
        reason: 'Lane one replaces lane zero at the same fresh tag.');
    await clk.nextPosedge;
    capture0.valid.inject(0);
    capture1.valid.inject(0);
    selectedCheckpoint.inject(2);
    await clk.nextNegedge;
    expect(
        dut.selectedMappings.map((mapping) => mapping.value.toInt()), [5, 6]);
    await Simulator.endSimulation();
  });

  test('recovery sequencer is ordered and stable while stalled', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final start = ReadyAndValidInterface<Logic>(Logic());
    final events = ReadyAndValidInterface<RecoveryEvent<Logic>>(RecoveryEvent(
        Logic(name: 'restored_mapping', width: 4),
        indexWidth: 2));
    final sourceEntries = List.generate(3, (_) => Logic(width: 4));
    final dut = ReadyValidRecoverySequencer(
        clk: clk,
        reset: reset,
        start: start,
        events: events,
        sourceEntries: sourceEntries);
    await dut.build();
    unawaited(Simulator.run());

    reset.inject(1);
    start.valid.inject(0);
    start.data.inject(0);
    events.ready.inject(0);
    for (final (index, entry) in sourceEntries.indexed) {
      entry.inject(index + 8);
    }
    await clk.nextPosedge;
    reset.inject(0);
    start.valid.inject(1);
    await clk.nextPosedge;
    start.valid.inject(0);
    for (final entry in sourceEntries) {
      entry.inject(0);
    }
    await clk.nextNegedge;
    expect(dut.busy.value, LogicValue.one);
    expect(events.valid.value, LogicValue.one);
    expect(events.data.index.value.toInt(), 0);
    expect(events.data.data.value.toInt(), 8);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(events.data.index.value.toInt(), 0,
        reason: 'The offered recovery event must remain stable while stalled.');

    events.ready.inject(1);
    for (var index = 0; index < 3; index++) {
      expect(events.data.index.value.toInt(), index);
      expect(events.data.data.value.toInt(), index + 8);
      expect(events.data.finalEntry.value.toInt(), index == 2 ? 1 : 0);
      await clk.nextPosedge;
      if (index != 2) {
        await clk.nextNegedge;
      }
    }
    await clk.nextNegedge;
    expect(dut.busy.value, LogicValue.zero);
    expect(dut.done.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('speculation allocations capture older active dependencies', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final allocation = ReadyAndValidInterface<SpeculationContext>(
        SpeculationContext(capacity: 4));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final dut = SpeculationTagManager(
        clk: clk,
        reset: reset,
        allocation: allocation,
        release: release,
        capacity: 4);
    await dut.build();
    unawaited(Simulator.run());

    reset.inject(1);
    allocation.ready.inject(0);
    release.valid.inject(0);
    release.data.tag.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    allocation.ready.inject(1);

    for (final expectedMask in [0, 1, 3]) {
      await clk.nextNegedge;
      expect(allocation.valid.value, LogicValue.one);
      expect(allocation.data.dependencyMask.value.toInt(), expectedMask);
      await clk.nextPosedge;
    }
    allocation.ready.inject(0);
    await clk.nextNegedge;
    expect(dut.activeMask.value.toInt(), 7);

    release.valid.inject(1);
    release.data.tag.inject(0);
    allocation.ready.inject(1);
    await clk.nextNegedge;
    expect(allocation.data.tag.value.toInt(), 0);
    expect(allocation.data.dependencyMask.value.toInt(), 6);
    await clk.nextPosedge;
    release.valid.inject(0);
    allocation.ready.inject(0);
    await clk.nextNegedge;
    expect(dut.activeMask.value.toInt(), 7);
    await clk.nextPosedge;
    release.valid.inject(1);
    release.data.tag.inject(1);
    await clk.nextNegedge;
    expect(allocation.data.tag.value.toInt(), 3,
        reason: 'The already retained tag must not change after a release.');
    expect(allocation.data.dependencyMask.value.toInt(), 5,
        reason: 'Dependencies exclude releases even while the tag is stalled.');
    await clk.nextPosedge;
    release.valid.inject(0);
    await clk.nextNegedge;
    expect(dut.activeMask.value.toInt(), 5);
    allocation.ready.inject(1);
    await clk.nextPosedge;
    allocation.ready.inject(0);
    await clk.nextNegedge;
    expect(dut.activeMask.value.toInt(), 13);
    await Simulator.endSimulation();
  });

  test('undo recovery walks mappings backward across nested checkpoints',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final record = ReadyAndValidInterface<RenameUndoEntry>(RenameUndoEntry(
        logicalTagWidth: 2, physicalTagWidth: 3, checkpointTagWidth: 2));
    final recover = ReadyAndValidInterface<Logic>(Logic(width: 2));
    final events = ReadyAndValidInterface<RecoveryEvent<Logic>>(
        RecoveryEvent(Logic(name: 'undo_mapping', width: 3), indexWidth: 2));
    final dut = ReadyValidRenameUndoLog(
        clk: clk,
        reset: reset,
        record: record,
        recover: recover,
        events: events,
        depth: 8);
    await dut.build();
    unawaited(Simulator.run());

    reset.inject(1);
    record.valid.inject(0);
    record.data.logicalTag.inject(0);
    record.data.stalePhysicalTag.inject(0);
    record.data.checkpointMarker.inject(0);
    record.data.checkpointTag.inject(0);
    recover.valid.inject(0);
    recover.data.inject(0);
    events.ready.inject(1);
    await clk.nextPosedge;
    reset.inject(0);

    Future<void> push(
        {required int logical,
        required int stale,
        required bool marker,
        required int checkpoint}) async {
      record.valid.inject(1);
      record.data.logicalTag.inject(logical);
      record.data.stalePhysicalTag.inject(stale);
      record.data.checkpointMarker.inject(marker ? 1 : 0);
      record.data.checkpointTag.inject(checkpoint);
      await clk.nextPosedge;
      record.valid.inject(0);
      await clk.nextNegedge;
    }

    await push(logical: 0, stale: 0, marker: true, checkpoint: 1);
    await push(logical: 1, stale: 2, marker: false, checkpoint: 0);
    await push(logical: 0, stale: 0, marker: true, checkpoint: 2);
    await push(logical: 3, stale: 5, marker: false, checkpoint: 0);

    recover.valid.inject(1);
    recover.data.inject(1);
    await clk.nextPosedge;
    recover.valid.inject(0);
    final observed = <(int, int, int, int)>[];
    while (observed.length < 3) {
      await clk.nextNegedge;
      if (events.valid.value == LogicValue.one) {
        observed.add((
          events.data.index.value.toInt(),
          events.data.data.value.toInt(),
          events.data.writeEnable.value.toInt(),
          events.data.finalEntry.value.toInt(),
        ));
      }
      await clk.nextPosedge;
    }
    expect(observed, [(3, 5, 1, 0), (1, 2, 1, 0), (0, 0, 0, 1)]);
    await clk.nextNegedge;
    expect(dut.busy.value, LogicValue.zero);
    expect(dut.recoveryFailed.value, LogicValue.zero);
    expect(dut.occupancy.value.toInt(), 0);
    await Simulator.endSimulation();
  });
}
