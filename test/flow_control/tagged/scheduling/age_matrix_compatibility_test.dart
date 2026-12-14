// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// age_matrix_compatibility_test.dart
// Tests for age matrix compatibility.
//
// 2026 October 9
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

void main() {
  tearDown(Simulator.reset);

  for (final multi in [false, true]) {
    for (final capacity in [1, 2, 3, 4]) {
      for (final model in multi ? [false, true] : [false]) {
        // A software age-ordered list is independent of the hardware matrix.
        test('age reference C$capacity multi=$multi model=$model', () async {
          final dut = _AgeHarness(capacity, multi: multi, model: model);
          await dut.build();
          final random = Random(0xace + capacity);
          final laneCount = multi ? 2 : 1;
          final width = max(1, capacity.log2Ceil) + 1;
          var order = <int>[];
          final vectors = <Vector>[];

          void cycle(List<int?> allocations, int? release,
              {bool reset = false}) {
            final inputs = <String, int>{
              'reset': reset ? 1 : 0,
              'releaseValid': release == null ? 0 : 1,
              'releaseBits': release ?? 0,
              for (var lane = 0; lane < laneCount; lane++) ...{
                'allocationValid$lane': allocations[lane] == null ? 0 : 1,
                'allocationTag$lane': allocations[lane] ?? 0,
              },
            };
            final before =
                _ageStep(order, allocations, release, capacity, multi: multi);
            vectors.add(Vector(
                {'clk': 0, ...inputs}, vectors.isEmpty ? {} : before.$2));
            order = reset ? [] : before.$1;
            vectors.add(Vector(
                {'clk': 1, ...inputs},
                _ageStep(order, allocations, release, capacity, multi: multi)
                    .$2));
          }

          cycle(List.filled(laneCount, null), null, reset: true);
          for (var index = 0; index < capacity; index++) {
            cycle([index, if (multi) null], null);
          }
          cycle(List.filled(laneCount, 0), null);
          cycle(List.filled(laneCount, 0), multi ? 1 : 0);
          for (var step = 0; step < 96; step++) {
            cycle(
              [
                for (var lane = 0; lane < laneCount; lane++)
                  if (random.nextBool()) random.nextInt(1 << width) else null,
              ],
              random.nextBool()
                  ? random.nextInt(1 << (multi ? capacity : width))
                  : null,
              reset: step % 31 == 30,
            );
          }
          await SimCompare.checkFunctionalVector(dut, vectors);
          if (!model) {
            checkIverilogVector(dut, vectors);
          }
        });
      }
    }
  }
}

(List<int>, Map<String, int>) _ageStep(
    List<int> order, List<int?> allocations, int? release, int capacity,
    {required bool multi}) {
  final next = List<int>.of(order);
  var invalidRelease = 0;
  var doubleRelease = 0;
  if (release != null) {
    if (multi) {
      for (var index = 0; index < capacity; index++) {
        if ((release & (1 << index)) != 0 && !next.remove(index)) {
          doubleRelease |= 1 << index;
        }
      }
    } else if (release >= capacity) {
      invalidRelease = 1;
    } else if (!next.remove(release)) {
      doubleRelease = 1;
    }
  }
  var invalidAllocations = 0;
  var duplicateAllocations = 0;
  for (var lane = 0; lane < allocations.length; lane++) {
    final index = allocations[lane];
    if (index == null) {
      continue;
    }
    if (index >= capacity) {
      invalidAllocations |= 1 << lane;
      continue;
    }
    final duplicate = next.contains(index);
    if (duplicate) {
      duplicateAllocations |= 1 << lane;
    }
    if (!duplicate || !multi) {
      next
        ..remove(index)
        ..add(index);
    }
  }
  var matrix = 0;
  for (var older = 0; older < order.length; older++) {
    for (var younger = older + 1; younger < order.length; younger++) {
      matrix |= 1 << (order[older] * capacity + order[younger]);
    }
  }
  return (
    next,
    {
      'validEntries': order.fold(0, (mask, index) => mask | (1 << index)),
      'olderThan': matrix,
      'invalidAllocations': invalidAllocations,
      'duplicateAllocations': duplicateAllocations,
      'invalidRelease': invalidRelease,
      'doubleRelease': doubleRelease,
      'releaseReady': 1,
      for (var lane = 0; lane < allocations.length; lane++)
        'allocationReady$lane': 1,
    },
  );
}

class _AgeHarness extends Module {
  _AgeHarness(int capacity, {required bool multi, required bool model}) {
    final width = max(1, capacity.log2Ceil) + 1;
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final releaseValid = addInput('releaseValid', Logic());
    final releaseData = addInput(
        'releaseBits', Logic(width: multi ? capacity : width),
        width: multi ? capacity : width);
    final allocations = [
      for (var lane = 0; lane < (multi ? 2 : 1); lane++)
        ReadyAndValidInterface(Logic(width: width))
          ..valid.gets(addInput('allocationValid$lane', Logic()))
          ..data.gets(addInput('allocationTag$lane', Logic(width: width),
              width: width)),
    ];
    for (var lane = 0; lane < allocations.length; lane++) {
      addOutput('allocationReady$lane') <= allocations[lane].ready;
    }
    if (multi) {
      final release = ReadyAndValidInterface(Logic(width: capacity))
        ..valid.gets(releaseValid)
        ..data.gets(releaseData);
      final tracker = MultiAgeMatrixTracker(
          clk: clk,
          reset: reset,
          allocations: allocations,
          releaseMask: release,
          entryCount: capacity,
          storageImplementation: model ? registerFileModelFunctor : null);
      addOutput('validEntries', width: capacity) <= tracker.validEntries;
      addOutput('olderThan', width: capacity * capacity) <= tracker.olderThan;
      addOutput('invalidAllocations', width: 2) <= tracker.invalidAllocations;
      addOutput('duplicateAllocations', width: 2) <=
          tracker.duplicateAllocations;
      addOutput('invalidRelease') <= Const(0);
      addOutput('doubleRelease', width: capacity) <= tracker.doubleReleaseMask;
      addOutput('releaseReady') <= release.ready;
    } else {
      final release = ReadyAndValidInterface(TagRelease(tagWidth: width))
        ..valid.gets(releaseValid)
        ..data.tag.gets(releaseData);
      final tracker = AgeMatrixTracker(
          clk: clk,
          reset: reset,
          allocation: allocations.single,
          release: release,
          entryCount: capacity);
      addOutput('validEntries', width: capacity) <= tracker.validEntries;
      addOutput('olderThan', width: capacity * capacity) <= tracker.olderThan;
      addOutput('invalidAllocations') <= tracker.invalidAllocation;
      addOutput('duplicateAllocations') <= tracker.duplicateAllocation;
      addOutput('invalidRelease') <= tracker.invalidRelease;
      addOutput('doubleRelease') <= tracker.doubleRelease;
      addOutput('releaseReady') <= release.ready;
    }
  }
}
