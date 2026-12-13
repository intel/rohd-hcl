// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_kv_cache_block_table_test.dart
// Tests for Kv Cache Block Table.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.endSimulation();
    await Simulator.reset();
  });

  test('binds, looks up, diagnoses duplicates, and bulk-invalidates blocks',
      () async {
    final fixture = _KvBlockTableFixture();
    await fixture.buildAndReset();

    await fixture.bind(
      entry: 1,
      sequence: 1,
      logicalBlock: 2,
      physicalBlock: 5,
      referenceCount: 2,
    );
    var result = await fixture.lookup(sequence: 1, logicalBlock: 2);
    expect(result.hit.value, LogicValue.one);
    expect(result.entryIndex.value.toInt(), 1);
    expect(result.physicalBlock.value.toInt(), 5);
    expect(result.referenceCount.value.toInt(), 2);
    expect(result.duplicateMatch.value, LogicValue.zero);
    await fixture.acceptLookup();

    await fixture.bind(
      entry: 0,
      sequence: 1,
      logicalBlock: 2,
      physicalBlock: 3,
      referenceCount: 1,
    );
    result = await fixture.lookup(sequence: 1, logicalBlock: 2);
    expect(result.hit.value, LogicValue.one);
    expect(result.entryIndex.value.toInt(), 0);
    expect(result.physicalBlock.value.toInt(), 3);
    expect(result.duplicateMatch.value, LogicValue.one);
    await fixture.acceptLookup();

    await fixture.invalidate(entryMask: 0x1);
    result = await fixture.lookup(sequence: 1, logicalBlock: 2);
    expect(result.hit.value, LogicValue.one);
    expect(result.entryIndex.value.toInt(), 1);
    expect(result.physicalBlock.value.toInt(), 5);
    expect(result.duplicateMatch.value, LogicValue.zero);
    await fixture.acceptLookup();

    await fixture.invalidate(invalidateAll: true);
    result = await fixture.lookup(sequence: 1, logicalBlock: 2);
    expect(result.hit.value, LogicValue.zero);
    expect(result.physicalBlock.value.toInt(), 0);
    expect(result.referenceCount.value.toInt(), 0);
    await Simulator.endSimulation();
  });
}

class _KvBlockTableFixture {
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic();
  final ReadyValidInterface<KvCacheBlockBinding> bindings = ReadyValidInterface(
    KvCacheBlockBinding(
      entryCount: 4,
      sequenceIdWidth: 2,
      logicalBlockWidth: 2,
      physicalBlockWidth: 3,
      referenceCountWidth: 2,
    ),
  );
  final ReadyValidInterface<KvCacheBlockLookup> lookups = ReadyValidInterface(
    KvCacheBlockLookup(sequenceIdWidth: 2, logicalBlockWidth: 2),
  );
  final ReadyValidInterface<KvCacheBlockLookupResult> lookupResults =
      ReadyValidInterface(
    KvCacheBlockLookupResult(
      entryCount: 4,
      physicalBlockWidth: 3,
      referenceCountWidth: 2,
    ),
  );
  final ReadyValidInterface<AssociativeInvalidationRequest> invalidations =
      ReadyValidInterface(
    AssociativeInvalidationRequest(entryCount: 4),
  );
  final ReadyValidInterface<Logic> invalidationCompletions =
      ReadyValidInterface(Logic(name: 'invalidationCompletion'));
  late final ReadyValidKvCacheBlockTable dut;

  _KvBlockTableFixture() {
    dut = ReadyValidKvCacheBlockTable(
      clk: clk,
      reset: reset,
      bindings: bindings,
      lookups: lookups,
      lookupResults: lookupResults,
      invalidations: invalidations,
      invalidationCompletions: invalidationCompletions,
      entryCount: 4,
      sequenceIdWidth: 2,
      logicalBlockWidth: 2,
      physicalBlockWidth: 3,
      referenceCountWidth: 2,
    );
  }

  Future<void> buildAndReset() async {
    await dut.build();
    Simulator.setMaxSimTime(10000);
    unawaited(Simulator.run());
    reset.inject(1);
    bindings.valid.inject(0);
    bindings.data.inject(0);
    lookups.valid.inject(0);
    lookups.data.inject(0);
    lookupResults.ready.inject(0);
    invalidations.valid.inject(0);
    invalidations.data.inject(0);
    invalidationCompletions.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
  }

  Future<void> bind({
    required int entry,
    required int sequence,
    required int logicalBlock,
    required int physicalBlock,
    required int referenceCount,
  }) async {
    bindings.data.entryIndex.inject(entry);
    bindings.data.sequenceId.inject(sequence);
    bindings.data.logicalBlock.inject(logicalBlock);
    bindings.data.physicalBlock.inject(physicalBlock);
    bindings.data.referenceCount.inject(referenceCount);
    bindings.data.entryValid.inject(1);
    bindings.valid.inject(1);
    await _waitForHigh(bindings.ready, 'binding ready');
    await clk.nextPosedge;
    bindings.valid.inject(0);
  }

  Future<KvCacheBlockLookupResult> lookup({
    required int sequence,
    required int logicalBlock,
  }) async {
    lookups.data.sequenceId.inject(sequence);
    lookups.data.logicalBlock.inject(logicalBlock);
    lookups.valid.inject(1);
    await _waitForHigh(lookups.ready, 'lookup ready');
    await clk.nextPosedge;
    lookups.valid.inject(0);
    await _waitForHigh(lookupResults.valid, 'lookup result', maxCycles: 20);
    return lookupResults.data;
  }

  Future<void> acceptLookup() async {
    lookupResults.ready.inject(1);
    await clk.nextPosedge;
    lookupResults.ready.inject(0);
  }

  Future<void> invalidate({
    int entryMask = 0,
    bool invalidateAll = false,
  }) async {
    invalidations.data.entryMask.inject(entryMask);
    invalidations.data.invalidateAll.inject(invalidateAll ? 1 : 0);
    invalidations.valid.inject(1);
    await _waitForHigh(invalidations.ready, 'invalidation ready');
    await clk.nextPosedge;
    invalidations.valid.inject(0);
    await _waitForHigh(
      invalidationCompletions.valid,
      'invalidation completion',
      maxCycles: 20,
    );
    invalidationCompletions.ready.inject(1);
    await clk.nextPosedge;
    invalidationCompletions.ready.inject(0);
  }

  Future<void> _waitForHigh(
    Logic signal,
    String description, {
    int maxCycles = 10,
  }) async {
    for (var cycle = 0;
        cycle < maxCycles && signal.value != LogicValue.one;
        cycle++) {
      await clk.nextNegedge;
    }
    expect(signal.value, LogicValue.one,
        reason: 'Timed out waiting for $description.');
  }
}
