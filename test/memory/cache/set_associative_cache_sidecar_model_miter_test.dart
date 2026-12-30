// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// set_associative_cache_sidecar_model_miter_test.dart
// Compares SetAssociativeCacheSidecars with SetAssociativeCacheSidecarModel.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

LogicValue _sampled(Logic signal) => signal.previousValue ?? signal.value;

Future<void> _compare(
    {required int setCount,
    required int wayCount,
    required int seed,
    MemoryConfiguration? memoryConfiguration}) async {
  final random = Random(seed);
  final layout = SetAssociativeCacheLayout(
    addrWidth: max(1, setCount.log2Ceil) + 2,
    setCount: setCount,
    wayCount: wayCount,
    lineWidth: 8,
  );
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic(name: 'reset');
  final update = Logic(name: 'update');
  final lookup = Logic(name: 'lookup');
  final invalidate = Logic(name: 'invalidate');
  final invalidateAll = Logic(name: 'invalidateAll');
  final updateRequest =
      SetAssociativeCacheUpdate<Logic>(layout, Logic(width: 8));
  final lookupRequest = SetAssociativeCacheLookup(layout);
  final invalidateRequest = SetAssociativeCacheSlot(layout);
  final slotReadRequest = SetAssociativeCacheSlot(layout);
  final sidecars = SetAssociativeCacheSidecars<Logic>(
    clk: clk,
    reset: reset,
    update: update,
    updateRequest: updateRequest,
    lookup: lookup,
    lookupRequest: lookupRequest,
    invalidateAll: invalidateAll,
    invalidate: invalidate,
    invalidateRequest: invalidateRequest,
    slotReadRequest: slotReadRequest,
    layout: layout,
    memoryConfiguration: memoryConfiguration,
  );
  await sidecars.build();

  final model = SetAssociativeCacheSidecarModel<int>(
      setCount: setCount, wayCount: wayCount);
  final tagCount = 1 << layout.tagWidth;
  final failures = <String>[];
  var hits = 0;
  var misses = 0;
  var validReads = 0;
  var cycle = 0;

  clk.posedge.listen((_) {
    cycle++;
    if (_sampled(reset) == LogicValue.one) {
      model.reset();
      return;
    }
    if (_sampled(lookup) == LogicValue.one) {
      final expected = model.lookup(
          set: _sampled(lookupRequest.set).toInt(),
          tag: _sampled(lookupRequest.tag).toInt());
      final result = sidecars.lookupResult;
      final actual = (
        hit: _sampled(result.hit).toBool(),
        way: _sampled(result.way).toInt(),
        data: _sampled(result.data).toInt(),
      );
      if (actual !=
          (expected.hit
              ? (hit: true, way: expected.way, data: expected.data!)
              : (hit: false, way: 0, data: 0))) {
        failures.add('cycle $cycle: lookup $actual, model $expected');
      }
      expected.hit ? hits++ : misses++;
    }
    // A slot is read by position; its tag and payload matter only if valid.
    final stored = model.read(
        set: _sampled(slotReadRequest.set).toInt(),
        way: _sampled(slotReadRequest.way).toInt());
    final contents = sidecars.slotContents!;
    final read = _sampled(contents.entryValid).toBool();
    if (read != stored.valid ||
        (read &&
            (_sampled(contents.tag).toInt() != stored.tag ||
                _sampled(contents.data).toInt() != stored.data))) {
      failures.add('cycle $cycle: slot read '
          '${_sampled(contents).toRadixString()}, model $stored');
    }
    if (read) {
      validReads++;
    }
    if (_sampled(update) == LogicValue.one) {
      model.update(
        set: _sampled(updateRequest.set).toInt(),
        way: _sampled(updateRequest.way).toInt(),
        tag: _sampled(updateRequest.tag).toInt(),
        data: _sampled(updateRequest.data).toInt(),
        valid: _sampled(updateRequest.entryValid).toBool(),
      );
    }
    if (_sampled(invalidate) == LogicValue.one) {
      model.invalidate(
          set: _sampled(invalidateRequest.set).toInt(),
          way: _sampled(invalidateRequest.way).toInt());
    }
    if (_sampled(invalidateAll) == LogicValue.one) {
      model.invalidateAll();
    }
  });
  clk.negedge.listen((_) {
    update.put(random.nextInt(3) == 0 ? 1 : 0);
    updateRequest.set.put(random.nextInt(setCount));
    updateRequest.way.put(random.nextInt(wayCount));
    updateRequest.tag.put(random.nextInt(tagCount));
    updateRequest.data.put(random.nextInt(256));
    updateRequest.entryValid.put(random.nextInt(5) == 0 ? 0 : 1);
    lookup.put(random.nextInt(4) == 0 ? 0 : 1);
    lookupRequest.set.put(random.nextInt(setCount));
    lookupRequest.tag.put(random.nextInt(tagCount));
    invalidate.put(random.nextInt(8) == 0 ? 1 : 0);
    invalidateRequest.set.put(random.nextInt(setCount));
    invalidateRequest.way.put(random.nextInt(wayCount));
    slotReadRequest.set.put(random.nextInt(setCount));
    slotReadRequest.way.put(random.nextInt(wayCount));
    invalidateAll.put(random.nextInt(60) == 0 ? 1 : 0);
  });

  reset.inject(1);
  for (final signal in [update, lookup, invalidate, invalidateAll]) {
    signal.inject(0);
  }
  Simulator.setMaxSimTime(10 * 600);
  unawaited(Simulator.run());
  await clk.nextNegedge;
  await clk.nextNegedge;
  reset.inject(0);
  await Simulator.simulationEnded;

  expect(failures, isEmpty);
  expect(hits, greaterThan(20));
  expect(misses, greaterThan(20));
  expect(validReads, greaterThan(20));
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('register-file sidecars match the model', () async {
    await _compare(
        setCount: 4,
        wayCount: 2,
        seed: 11,
        memoryConfiguration:
            const MemoryConfiguration(backing: MemoryBacking.flop));
  });

  for (final (setCount, wayCount) in [(1, 1), (2, 2), (4, 3)]) {
    test('sidecars match the model, $setCount sets, $wayCount ways', () async {
      await _compare(
          setCount: setCount, wayCount: wayCount, seed: setCount * wayCount);
    });
  }
}
