// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tag_generation_tracker_test.dart
// Scalar generation-adapter reference and nested-composition tests.
//
// 2026 October 9
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  for (final capacity in [1, 2, 3, 4]) {
    test('scalar generation reference trace at capacity $capacity', () async {
      final clk = Logic();
      final reset = Logic();
      final releaseValid = Logic();
      final releaseTag = Logic(width: capacity.bitLength);
      final lookupTag = Logic(width: capacity.bitLength);
      final observedTag = Logic(width: capacity.bitLength);
      final observedGeneration = Logic(width: 2);
      final harness = _GenerationHarness(
          clk, reset, releaseValid, releaseTag, lookupTag,
          observedTag: observedTag,
          observedGeneration: observedGeneration,
          capacity: capacity);
      await harness.build();
      final rtl = harness.dumpSystemVerilog();
      expect(rtl, contains('module TagGenerationTracker_C${capacity}_G2'));
      expect(rtl, contains('module MultiTagGenerationTracker_'));

      clk.inject(0);
      reset.inject(1);
      releaseValid.inject(0);
      releaseTag.inject(0);
      lookupTag.inject(0);
      observedTag.inject(0);
      observedGeneration.inject(0);
      await _cycle(clk);
      reset.inject(0);
      final generations = List.filled(capacity, 0);

      // Repeated releases wrap counters; oversized ports also exercise invalid
      // lookups after entry zero has acquired a nonzero generation.
      for (var cycle = 0; cycle < 64; cycle++) {
        final releasing = cycle % 5 != 4;
        final released = cycle % (capacity + 1);
        final lookup = cycle % 4 == 1 ? capacity : released;
        final observed = cycle % 4 == 3 ? capacity : released;
        final generation =
            observed < capacity ? (generations[observed] + (cycle % 2)) & 3 : 0;
        releaseValid.inject(releasing ? 1 : 0);
        releaseTag.inject(released);
        lookupTag.inject(lookup);
        observedTag.inject(observed);
        observedGeneration.inject(generation);
        await Simulator.tick();

        final afterRelease = List<int>.of(generations);
        if (releasing && released < capacity) {
          afterRelease[released] = (afterRelease[released] + 1) & 3;
        }
        final reason = 'capacity=$capacity cycle=$cycle';
        expect(harness.output('releaseReady').value, LogicValue.one,
            reason: reason);
        expect(harness.output('current').value.toInt(),
            lookup < capacity ? generations[lookup] : 0,
            reason: reason);
        expect(harness.output('allocation').value.toInt(),
            lookup < capacity ? afterRelease[lookup] : 0,
            reason: reason);
        expect(harness.output('observed').value.toBool(),
            observed < capacity && generation == generations[observed],
            reason: reason);
        expect(harness.output('observedAfterRelease').value.toBool(),
            observed < capacity && generation == afterRelease[observed],
            reason: reason);
        expect(
            harness.output('invalidLookup').value.toBool(), lookup >= capacity,
            reason: reason);
        expect(harness.output('invalidObserved').value.toBool(),
            observed >= capacity,
            reason: reason);
        expect(harness.output('invalidRelease').value.toBool(),
            releasing && released >= capacity,
            reason: reason);
        expect(harness.output('observed').value,
            harness.output('multiObserved').value,
            reason: reason);
        expect(harness.output('observedAfterRelease').value,
            harness.output('multiObservedAfterRelease').value,
            reason: reason);
        if (lookup < capacity) {
          expect(harness.output('allocation').value,
              harness.output('multiAllocation').value,
              reason: reason);
        }
        await _cycle(clk);
        generations.setAll(0, afterRelease);
        for (var index = 0; index < capacity; index++) {
          expect(harness.output('generation$index').value.toInt(),
              generations[index],
              reason: reason);
        }
      }
    });
  }
}

Future<void> _cycle(Logic clk) async {
  await Simulator.tick();
  clk.inject(1);
  await Simulator.tick();
  clk.inject(0);
  await Simulator.tick();
}

class _GenerationHarness extends Module {
  _GenerationHarness(Logic clk, Logic reset, Logic releaseValid,
      Logic releaseTag, Logic lookupTag,
      {required Logic observedTag,
      required Logic observedGeneration,
      required int capacity}) {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    releaseValid = addInput('releaseValid', releaseValid);
    releaseTag = addInput('releaseTag', releaseTag, width: releaseTag.width);
    lookupTag = addInput('lookupTag', lookupTag, width: lookupTag.width);
    observedTag =
        addInput('observedTag', observedTag, width: observedTag.width);
    observedGeneration =
        addInput('observedGeneration', observedGeneration, width: 2);
    final release =
        ReadyAndValidInterface(TagRelease(tagWidth: releaseTag.width));
    release.valid <= releaseValid;
    release.data.tag <= releaseTag;
    final identity =
        GenerationalTag(tagWidth: releaseTag.width, generationWidth: 2);
    identity.tag <= observedTag;
    identity.generation <= observedGeneration;
    final scalar = TagGenerationTracker(
        clk: clk,
        reset: reset,
        release: release,
        lookupTag: lookupTag,
        observedIdentity: identity,
        capacity: capacity,
        generationWidth: 2);
    addOutput('releaseReady') <= release.ready;
    addOutput('current', width: 2) <= scalar.currentGeneration;
    addOutput('allocation', width: 2) <= scalar.allocationGeneration;
    addOutput('observed') <= scalar.observedCurrent;
    addOutput('observedAfterRelease') <= scalar.observedCurrentAfterRelease;
    addOutput('invalidLookup') <= scalar.invalidLookupTag;
    addOutput('invalidObserved') <= scalar.invalidObservedTag;
    addOutput('invalidRelease') <= scalar.invalidReleaseTag;

    final releaseMask = ReadyAndValidInterface(Logic(width: capacity));
    releaseMask.valid <= releaseValid;
    releaseMask.data <=
        [for (var index = 0; index < capacity; index++) releaseTag.eq(index)]
            .rconcat();
    final multi = MultiTagGenerationTracker(
        clk: clk,
        reset: reset,
        releaseMask: releaseMask,
        allocationTags: [lookupTag],
        observedIdentities: [identity],
        capacity: capacity,
        generationWidth: 2);
    addOutput('multiAllocation', width: 2) <=
        multi.allocationGenerations.single;
    addOutput('multiObserved') <= multi.observedCurrent;
    addOutput('multiObservedAfterRelease') <= multi.observedCurrentAfterRelease;
    for (var index = 0; index < capacity; index++) {
      addOutput('generation$index', width: 2) <=
          multi.currentGenerations[index];
    }
  }
}
