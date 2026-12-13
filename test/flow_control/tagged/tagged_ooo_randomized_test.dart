// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_ooo_randomized_test.dart
// Deterministic randomized verification for tagged out-of-order state.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('randomized lifecycle state matches cancellation quarantine model',
      () async {
    const capacity = 3;
    final random = Random(0x1a2b3c);
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final allocation = ReadyAndValidInterface<Tagged<Logic>>(
        Tagged(Logic(name: 'owner', width: 8), tagWidth: 2));
    final cancel = ReadyAndValidInterface<TagCancel>(
        TagCancel(tagWidth: 2, reasonWidth: 2));
    final release = ReadyAndValidInterface<TagRelease>(TagRelease(tagWidth: 2));
    final lookupTag = Logic(width: 2);
    final dut = TaggedLifecycleTracker(
        clk: clk,
        reset: reset,
        allocation: allocation,
        cancel: cancel,
        release: release,
        lookupTag: lookupTag,
        capacity: capacity);
    await dut.build();
    unawaited(Simulator.run());

    reset.inject(1);
    allocation.valid.inject(0);
    allocation.data.inject(0);
    cancel.valid.inject(0);
    cancel.data.inject(0);
    release.valid.inject(0);
    release.data.inject(0);
    lookupTag.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    final live = List.filled(capacity, false);
    final canceled = List.filled(capacity, false);
    final owners = List.filled(capacity, 0);

    for (var cycle = 0; cycle < 200; cycle++) {
      final allocationValid = random.nextBool();
      final cancelValid = random.nextInt(3) == 0;
      final releaseValid = random.nextInt(3) == 0;
      final allocationTag = random.nextInt(4);
      final cancelTag = random.nextInt(4);
      final releaseTag = random.nextInt(4);
      final owner = random.nextInt(256);
      allocation.valid.inject(allocationValid ? 1 : 0);
      allocation.data.tag.inject(allocationTag);
      allocation.data.data.inject(owner);
      cancel.valid.inject(cancelValid ? 1 : 0);
      cancel.data.tag.inject(cancelTag);
      cancel.data.reason.inject(random.nextInt(4));
      release.valid.inject(releaseValid ? 1 : 0);
      release.data.tag.inject(releaseTag);
      lookupTag.inject(random.nextInt(capacity));
      await clk.nextPosedge;

      for (var tag = 0; tag < capacity; tag++) {
        final allocate = allocationValid && allocationTag == tag;
        final releaseEntry = releaseValid && releaseTag == tag && live[tag];
        final cancelEntry =
            cancelValid && cancelTag == tag && (live[tag] || allocate);
        live[tag] = (live[tag] && !releaseEntry) || allocate;
        canceled[tag] =
            (canceled[tag] && !releaseEntry && !allocate) || cancelEntry;
        if (allocate) {
          owners[tag] = owner;
        }
      }
      await clk.nextNegedge;
      final expectedLive = [
        for (var tag = 0; tag < capacity; tag++)
          if (live[tag]) 1 << tag
      ].fold(0, (left, right) => left | right);
      final expectedCanceled = [
        for (var tag = 0; tag < capacity; tag++)
          if (canceled[tag]) 1 << tag
      ].fold(0, (left, right) => left | right);
      expect(dut.liveTags.value.toInt(), expectedLive,
          reason: 'live mismatch at randomized cycle $cycle');
      expect(dut.canceledTags.value.toInt(), expectedCanceled,
          reason: 'cancel mismatch at randomized cycle $cycle');
      for (var tag = 0; tag < capacity; tag++) {
        if (live[tag]) {
          expect(dut.entryData[tag].value.toInt(), owners[tag],
              reason: 'owner mismatch for tag $tag at cycle $cycle');
        }
      }
    }
    await Simulator.endSimulation();
  });

  test('randomized rename bypass and recovery match an ordered map model',
      () async {
    const logicalCount = 3;
    final random = Random(0x4d5e6f);
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final updates = List.generate(
        2,
        (lane) => ReadyAndValidInterface(RenameUpdate(
            logicalTagWidth: 2,
            physicalTagWidth: 4,
            name: 'random_update_$lane')));
    final lookup = Logic(width: 2);
    final recoveryActive = Logic();
    final recovery = ReadyAndValidInterface(RecoveryEvent(
        Logic(name: 'random_recovery_data', width: 4),
        indexWidth: 2));
    final dut = RenameMap(
        clk: clk,
        reset: reset,
        updates: updates,
        lookupLogicalTags: [lookup],
        recoveryActive: recoveryActive,
        recovery: recovery,
        logicalCount: logicalCount);
    await dut.build();
    unawaited(Simulator.run());

    reset.inject(1);
    for (final update in updates) {
      update.valid.inject(0);
      update.data.inject(0);
    }
    recoveryActive.inject(0);
    recovery.valid.inject(0);
    recovery.data.inject(0);
    lookup.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    final mappings = [0, 1, 2];

    for (var cycle = 0; cycle < 160; cycle++) {
      final recovering = random.nextInt(5) == 0;
      recoveryActive.inject(recovering ? 1 : 0);
      final updateValid = <bool>[];
      final updateTags = <int>[];
      final updateValues = <int>[];
      for (var lane = 0; lane < updates.length; lane++) {
        updateValid.add(random.nextBool());
        updateTags.add(random.nextInt(logicalCount));
        updateValues.add(random.nextInt(16));
        updates[lane].valid.inject(updateValid[lane] ? 1 : 0);
        updates[lane].data.logicalTag.inject(updateTags[lane]);
        updates[lane].data.physicalTag.inject(updateValues[lane]);
      }
      final recoveryValid = recovering && random.nextBool();
      final recoveryTag = random.nextInt(logicalCount);
      final recoveryValue = random.nextInt(16);
      recovery.valid.inject(recoveryValid ? 1 : 0);
      recovery.data.index.inject(recoveryTag);
      recovery.data.data.inject(recoveryValue);
      recovery.data.finalEntry.inject(random.nextBool() ? 1 : 0);
      recovery.data.writeEnable.inject(1);
      final lookupTag = random.nextInt(logicalCount);
      lookup.inject(lookupTag);
      await clk.nextNegedge;

      final visible = [...mappings];
      for (var lane = 0; lane < updates.length; lane++) {
        expect(dut.stalePhysicalTags[lane].value.toInt(),
            visible[updateTags[lane]],
            reason: 'stale lane $lane mismatch at cycle $cycle');
        if (!recovering && updateValid[lane]) {
          visible[updateTags[lane]] = updateValues[lane];
        }
      }
      if (recoveryValid) {
        visible[recoveryTag] = recoveryValue;
      }
      expect(dut.lookupPhysicalTags.single.value.toInt(), visible[lookupTag],
          reason: 'lookup mismatch at cycle $cycle');
      await clk.nextPosedge;
      mappings
        ..clear()
        ..addAll(visible);
    }
    await Simulator.endSimulation();
  });

  test('randomized forwarding agrees with youngest-overlap software model',
      () async {
    const entryCount = 5;
    final random = Random(0x708192);
    final older = Logic(width: entryCount);
    final matches = Logic(width: entryCount);
    final overlaps = Logic(width: entryCount);
    final coverage = Logic(width: entryCount);
    final sequences = List.generate(entryCount, (_) => Logic(width: 5));
    final dut = StoreForwardSelector(
        olderStores: older,
        addressMatches: matches,
        byteOverlaps: overlaps,
        fullCoverage: coverage,
        storeSequences: sequences,
        maximumLiveEntries: 8);
    await dut.build();
    unawaited(Simulator.run());

    bool isOlder(int candidate, int selected) {
      final difference = (selected - candidate) & 0x1f;
      return difference != 0 && difference < 0x10;
    }

    for (var iteration = 0; iteration < 300; iteration++) {
      final olderValue = random.nextInt(1 << entryCount);
      final matchValue = random.nextInt(1 << entryCount);
      final overlapValue = random.nextInt(1 << entryCount);
      final coverageValue = random.nextInt(1 << entryCount);
      final sequenceBase = random.nextInt(32);
      final sequenceValues = List.generate(
          entryCount, (_) => (sequenceBase + random.nextInt(8)) & 0x1f);
      older.inject(olderValue);
      matches.inject(matchValue);
      overlaps.inject(overlapValue);
      coverage.inject(coverageValue);
      for (var index = 0; index < entryCount; index++) {
        sequences[index].inject(sequenceValues[index]);
      }
      await Simulator.tick();

      int? selected;
      for (var index = 0; index < entryCount; index++) {
        final candidate = ((olderValue >> index) & 1) != 0 &&
            ((matchValue >> index) & 1) != 0 &&
            ((overlapValue >> index) & 1) != 0;
        if (candidate &&
            (selected == null ||
                isOlder(sequenceValues[selected], sequenceValues[index]))) {
          selected = index;
        }
      }
      expect(dut.memoryRequired.value.toInt(), selected == null ? 1 : 0);
      expect(dut.selectedIndex.value.toInt(), selected ?? 0);
      final selectedCovers =
          selected != null && ((coverageValue >> selected) & 1) != 0;
      expect(dut.forwardValid.value.toInt(), selectedCovers ? 1 : 0);
      expect(dut.replayRequired.value.toInt(),
          selected != null && !selectedCovers ? 1 : 0);
    }
    await Simulator.endSimulation();
  });

  test('minimal capacities elaborate without unnecessary width assumptions',
      () async {
    final scoreboard = Scoreboard(
        clk: Logic(),
        reset: Logic(),
        markBusy: ReadyAndValidInterface(Logic()),
        markReady: ReadyAndValidInterface(TagRelease(tagWidth: 1)),
        queryTags: [Logic()],
        capacity: 1);
    await scoreboard.build();
    expect(scoreboard.dumpSystemVerilog(), contains('Scoreboard_C1_Q1_T1'));

    final recovery = ReadyAndValidInterface(
        RecoveryEvent(Logic(name: 'minimal_recovery_data'), indexWidth: 1));
    final rename = RenameMap(
        clk: Logic(),
        reset: Logic(),
        updates: [
          ReadyAndValidInterface(
              RenameUpdate(logicalTagWidth: 1, physicalTagWidth: 1))
        ],
        lookupLogicalTags: [Logic()],
        recoveryActive: Logic(),
        recovery: recovery,
        logicalCount: 1);
    await rename.build();
    expect(rename.dumpSystemVerilog(), contains('RenameMap_L1_U1_Q1_P1'));

    final olderStores = OlderStoreMaskTracker(
        clk: Logic(),
        reset: Logic(),
        storeAllocation: ReadyAndValidInterface(Logic()),
        storeRelease: ReadyAndValidInterface(TagRelease(tagWidth: 1)),
        loadAllocation: ReadyAndValidInterface(Logic()),
        loadRelease: ReadyAndValidInterface(TagRelease(tagWidth: 1)),
        selectedLoad: Logic(),
        storeCount: 1,
        loadCount: 1);
    await olderStores.build();
    expect(olderStores.dumpSystemVerilog(),
        contains('OlderStoreMaskTracker_S1_L1_StoreFirst'));
  });
}
