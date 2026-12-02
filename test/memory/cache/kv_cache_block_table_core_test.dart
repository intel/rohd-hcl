// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// kv_cache_block_table_core_test.dart
// Tests the protocol-neutral paged KV-cache block table.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('binds, looks up, diagnoses duplicates, and bulk-invalidates blocks',
      () async {
    final fixture = _Fixture();
    await fixture.buildAndReset();

    await fixture.bind(
        entry: 1, sequence: 1, logicalBlock: 2, physical: 5, references: 2);
    var result = await fixture.lookup(sequence: 1, logicalBlock: 2);
    expect(result.hit.value, LogicValue.one);
    expect(result.entryIndex.value.toInt(), 1);
    expect(result.physicalBlock.value.toInt(), 5);
    expect(result.referenceCount.value.toInt(), 2);
    expect(result.duplicateMatch.value, LogicValue.zero);
    await fixture.consumeLookup();

    await fixture.bind(
        entry: 0, sequence: 1, logicalBlock: 2, physical: 3, references: 1);
    result = await fixture.lookup(sequence: 1, logicalBlock: 2);
    expect(result.entryIndex.value.toInt(), 0);
    expect(result.physicalBlock.value.toInt(), 3);
    expect(result.duplicateMatch.value, LogicValue.one);
    await fixture.consumeLookup();

    await fixture.invalidate(entryMask: 0x1);
    result = await fixture.lookup(sequence: 1, logicalBlock: 2);
    expect(result.entryIndex.value.toInt(), 1);
    expect(result.physicalBlock.value.toInt(), 5);
    expect(result.duplicateMatch.value, LogicValue.zero);
    await fixture.consumeLookup();

    await fixture.invalidate(invalidateAll: true);
    result = await fixture.lookup(sequence: 1, logicalBlock: 2);
    expect(result.hit.value, LogicValue.zero);
    expect(result.physicalBlock.value.toInt(), 0);
    expect(result.referenceCount.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('invalidation updates take priority over a pending binding', () async {
    final fixture = _Fixture();
    await fixture.buildAndReset();
    await fixture.bind(
        entry: 2, sequence: 3, logicalBlock: 1, physical: 6, references: 1);

    fixture.offerBinding(
        entry: 3, sequence: 2, logicalBlock: 3, physical: 4, references: 3);
    fixture.invalidation.entryMask.inject(0x4);
    fixture.invalidation.invalidateAll.inject(0);
    fixture.invalidateOffer.inject(1);
    await fixture.clk.nextNegedge;
    expect(fixture.dut.invalidateAccepted.value, LogicValue.one);
    expect(fixture.dut.installAccepted.value, LogicValue.one,
        reason: 'no invalidation update is pending yet');
    await fixture.clk.nextPosedge;
    fixture.invalidateOffer.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.dut.invalidationBusy.value, LogicValue.one);
    expect(fixture.dut.canInstall.value, LogicValue.zero);
    expect(fixture.dut.installAccepted.value, LogicValue.zero);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    fixture.bindOffer.inject(0);
    await fixture.waitForHigh(fixture.dut.invalidationCompletionValid);
    fixture.consumeInvalidationCompletion.inject(1);
    await fixture.clk.nextPosedge;
    fixture.consumeInvalidationCompletion.inject(0);

    var result = await fixture.lookup(sequence: 3, logicalBlock: 1);
    expect(result.hit.value, LogicValue.zero);
    await fixture.consumeLookup();
    result = await fixture.lookup(sequence: 2, logicalBlock: 3);
    expect(result.hit.value, LogicValue.one);
    expect(result.entryIndex.value.toInt(), 3);
    expect(result.physicalBlock.value.toInt(), 4);
    await Simulator.endSimulation();
  });

  test('rejects mismatched payload shapes', () {
    expect(
      () => KvCacheBlockTable(
        clk: Logic(),
        reset: Logic(),
        install: Logic(),
        binding: KvCacheBlockBinding(
            entryCount: 4,
            sequenceIdWidth: 2,
            logicalBlockWidth: 2,
            physicalBlockWidth: 3,
            referenceCountWidth: 2),
        lookup: Logic(),
        lookupRequest:
            KvCacheBlockLookup(sequenceIdWidth: 3, logicalBlockWidth: 2),
        consumeResult:
            StaticOrRuntimeParameter.runtime(Logic(), name: 'consumeResult'),
        invalidate: Logic(),
        invalidation: AssociativeInvalidationRequest(entryCount: 4),
        consumeInvalidationCompletion: StaticOrRuntimeParameter.runtime(Logic(),
            name: 'consumeInvalidationCompletion'),
      ),
      throwsArgumentError,
    );
  });
}

class _Fixture {
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic();
  final Logic bindOffer = Logic();
  final Logic lookupOffer = Logic();
  final Logic consumeResult = Logic();
  final Logic invalidateOffer = Logic();
  final Logic consumeInvalidationCompletion = Logic();
  final binding = KvCacheBlockBinding(
    entryCount: 4,
    sequenceIdWidth: 2,
    logicalBlockWidth: 2,
    physicalBlockWidth: 3,
    referenceCountWidth: 2,
  );
  final lookupRequest =
      KvCacheBlockLookup(sequenceIdWidth: 2, logicalBlockWidth: 2);
  final invalidation = AssociativeInvalidationRequest(entryCount: 4);
  late final KvCacheBlockTable dut;

  _Fixture() {
    dut = KvCacheBlockTable(
      clk: clk,
      reset: reset,
      install: bindOffer,
      binding: binding,
      lookup: lookupOffer,
      lookupRequest: lookupRequest,
      consumeResult: StaticOrRuntimeParameter.runtime(consumeResult,
          name: 'consumeResult'),
      invalidate: invalidateOffer,
      invalidation: invalidation,
      consumeInvalidationCompletion: StaticOrRuntimeParameter.runtime(
          consumeInvalidationCompletion,
          name: 'consumeInvalidationCompletion'),
    );
  }

  Future<void> buildAndReset() async {
    await dut.build();
    Simulator.setMaxSimTime(10000);
    unawaited(Simulator.run());
    reset.inject(1);
    for (final signal in [
      bindOffer,
      lookupOffer,
      consumeResult,
      invalidateOffer,
      consumeInvalidationCompletion,
      binding,
      lookupRequest,
      invalidation,
    ]) {
      signal.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);
  }

  void offerBinding({
    required int entry,
    required int sequence,
    required int logicalBlock,
    required int physical,
    required int references,
  }) {
    binding.entryIndex.inject(entry);
    binding.sequenceId.inject(sequence);
    binding.logicalBlock.inject(logicalBlock);
    binding.physicalBlock.inject(physical);
    binding.referenceCount.inject(references);
    binding.entryValid.inject(1);
    bindOffer.inject(1);
  }

  Future<void> bind({
    required int entry,
    required int sequence,
    required int logicalBlock,
    required int physical,
    required int references,
  }) async {
    offerBinding(
        entry: entry,
        sequence: sequence,
        logicalBlock: logicalBlock,
        physical: physical,
        references: references);
    await waitForHigh(dut.installAccepted);
    await clk.nextPosedge;
    bindOffer.inject(0);
  }

  Future<KvCacheBlockLookupResult> lookup({
    required int sequence,
    required int logicalBlock,
  }) async {
    lookupRequest.sequenceId.inject(sequence);
    lookupRequest.logicalBlock.inject(logicalBlock);
    lookupOffer.inject(1);
    await waitForHigh(dut.lookupAccepted);
    await clk.nextPosedge;
    lookupOffer.inject(0);
    await waitForHigh(dut.resultValid, maxCycles: 20);
    return dut.result;
  }

  Future<void> consumeLookup() async {
    consumeResult.inject(1);
    await clk.nextPosedge;
    consumeResult.inject(0);
  }

  Future<void> invalidate(
      {int entryMask = 0, bool invalidateAll = false}) async {
    invalidation.entryMask.inject(entryMask);
    invalidation.invalidateAll.inject(invalidateAll ? 1 : 0);
    invalidateOffer.inject(1);
    await waitForHigh(dut.invalidateAccepted);
    await clk.nextPosedge;
    invalidateOffer.inject(0);
    await waitForHigh(dut.invalidationCompletionValid, maxCycles: 20);
    consumeInvalidationCompletion.inject(1);
    await clk.nextPosedge;
    consumeInvalidationCompletion.inject(0);
  }

  Future<void> waitForHigh(Logic signal, {int maxCycles = 10}) async {
    for (var cycle = 0;
        cycle < maxCycles && signal.value != LogicValue.one;
        cycle++) {
      await clk.nextNegedge;
    }
    expect(signal.value, LogicValue.one,
        reason: 'Timed out waiting for ${signal.name}.');
  }
}
