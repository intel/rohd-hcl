// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// index_allocator_model_miter_test.dart
// Compares the RTL index allocator cores with IndexAllocatorModel.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

LogicValue _sampled(Logic signal) => signal.previousValue ?? signal.value;

/// Drives random allocate and release offers into [create]'s core and checks
/// every accepted action, the available count and exhaustion against
/// [IndexAllocatorModel].
Future<void> _compare(
    int capacity,
    IndexAllocatorCore Function(
            Logic clk, Logic reset, Logic allocate, Logic release, Logic index)
        create,
    int seed) async {
  final random = Random(seed);
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic(name: 'reset');
  final allocate = Logic(name: 'allocate');
  final release = Logic(name: 'release');
  final releaseIndex =
      Logic(name: 'releaseIndex', width: max(1, capacity.log2Ceil));
  final core = create(clk, reset, allocate, release, releaseIndex);
  await (core as Module).build();

  final model = IndexAllocatorModel(capacity: capacity);
  final held = <int>[];
  int? offeredRelease;
  var allocations = 0;
  var releases = 0;
  var exhaustedCycles = 0;
  var checkedCycles = 0;
  final failures = <String>[];

  clk.posedge.listen((_) {
    if (_sampled(reset) == LogicValue.one ||
        _sampled(core.initializing) == LogicValue.one) {
      return;
    }
    checkedCycles++;
    final available = _sampled(core.availableCount);
    if (!available.isValid || available.toInt() != model.availableCount) {
      failures.add('cycle $checkedCycles: availableCount $available, '
          'model ${model.availableCount}');
    }
    if (_sampled(core.exhausted).toBool() != model.exhausted) {
      failures.add('cycle $checkedCycles: exhausted mismatch');
    }
    if (model.exhausted) {
      exhaustedCycles++;
    }
    if (_sampled(core.allocateAccepted) == LogicValue.one) {
      final index = _sampled(core.allocatedIndex).toInt();
      final expected = model.allocate();
      if (expected != index) {
        failures.add('cycle $checkedCycles: allocated $index, model $expected');
      }
      held.add(index);
      allocations++;
    }
    if (_sampled(core.releaseAccepted) == LogicValue.one) {
      final result = model.release(offeredRelease!);
      if (!result.accepted) {
        failures.add('cycle $checkedCycles: model rejected a release');
      }
      held.remove(offeredRelease);
      offeredRelease = null;
      releases++;
    }
  });
  var cycle = 0;
  clk.negedge.listen((_) {
    // Alternate allocation-heavy and release-heavy phases so the allocator
    // both exhausts and refills.
    final draining = (cycle++ ~/ 25).isEven;
    allocate.put(random.nextInt(4) == 0 ? 0 : 1);
    if (offeredRelease == null &&
        held.isNotEmpty &&
        random.nextInt(8) < (draining ? 1 : 6)) {
      offeredRelease = held[random.nextInt(held.length)];
    }
    release.put(offeredRelease == null ? 0 : 1);
    releaseIndex.put(offeredRelease ?? 0);
  });

  reset.inject(1);
  allocate.inject(0);
  release.inject(0);
  releaseIndex.inject(0);
  Simulator.setMaxSimTime(10 * (40 + 400));
  unawaited(Simulator.run());
  await clk.nextNegedge;
  await clk.nextNegedge;
  reset.inject(0);
  await Simulator.simulationEnded;

  expect(failures, isEmpty);
  expect(allocations, greaterThan(4 * capacity));
  expect(releases, greaterThan(4 * capacity));
  expect(exhaustedCycles, greaterThan(0),
      reason: 'the workload must exhaust the allocator');
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  for (final capacity in [1, 4, 5]) {
    for (final latency in [1, 2]) {
      test(
          'memory index allocator matches the model, capacity $capacity, '
          'latency $latency', () async {
        await _compare(
            capacity,
            (clk, reset, allocate, release, index) => MemoryIndexAllocatorCore(
                  clk: clk,
                  reset: reset,
                  allocate: allocate,
                  release: release,
                  releaseIndex: index,
                  capacity: capacity,
                  memoryReadLatency: latency,
                ),
            capacity * 10 + latency);
      });

      for (final prefetchDepth in {1, min(capacity, latency + 1)}) {
        test(
            'free index queue matches the model, capacity $capacity, '
            'latency $latency, prefetch $prefetchDepth', () async {
          await _compare(
              capacity,
              (clk, reset, allocate, release, index) => FreeIndexQueueCore(
                    clk: clk,
                    reset: reset,
                    allocate: allocate,
                    release: release,
                    releaseIndex: index,
                    capacity: capacity,
                    prefetchDepth: prefetchDepth,
                    memoryReadLatency: latency,
                  ),
              capacity * 100 + latency * 10 + prefetchDepth);
        });
      }
    }
  }
}
