// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_storage_compatibility_test.dart
// Tests for tagged storage compatibility.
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

enum _OwnerKind { scalar, multi, completion }

class _TaggedStorageHarness extends Module {
  _TaggedStorageHarness(_OwnerKind kind, int capacity, int tagWidth)
      : super(
            name: 'tagged_storage_harness',
            definitionName: 'TaggedStorageHarness_${kind.name}_C$capacity') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final quiesce = addInput('quiesce', Logic());
    final lookup = addInput('lookup', Logic(width: tagWidth), width: tagWidth);
    final release = ReadyAndValidInterface(Logic(width: capacity));
    final cancelMask = ReadyAndValidInterface(Logic(width: capacity));
    release.valid <= addInput('releaseValid', Logic());
    release.data <=
        addInput('releaseMask', Logic(width: capacity), width: capacity);
    cancelMask.valid <= addInput('cancelMaskValid', Logic());
    cancelMask.data <=
        addInput('cancelMask', Logic(width: capacity), width: capacity);
    final releaseTag =
        addInput('releaseTag', Logic(width: tagWidth), width: tagWidth);
    final cancelValid = addInput('cancelValid', Logic());
    final cancelTag =
        addInput('cancelTag', Logic(width: tagWidth), width: tagWidth);
    final writes = [
      for (var lane = 0; lane < (kind == _OwnerKind.scalar ? 1 : 2); lane++)
        ReadyAndValidInterface(Tagged(
          MaskedLaneResult(laneCount: 2, laneWidth: 4, name: 'owner$lane'),
          tagWidth: tagWidth,
        )),
    ];
    for (var lane = 0; lane < writes.length; lane++) {
      writes[lane].valid <= addInput('writeValid$lane', Logic());
      writes[lane].data.tag <=
          addInput('writeTag$lane', Logic(width: tagWidth), width: tagWidth);
      writes[lane].data.data.data <=
          addInput('writeValue$lane', Logic(width: 8), width: 8);
      writes[lane].data.data.laneMask <=
          addInput('writeMask$lane', Logic(width: 2), width: 2);
    }

    late final Logic occupied;
    late final Logic canceled;
    late final Logic count;
    late final Logic lookupLive;
    late final Logic lookupCanceled;
    late final MaskedLaneResult data;
    if (kind == _OwnerKind.scalar) {
      final tagRelease = ReadyAndValidInterface(TagRelease(tagWidth: tagWidth));
      tagRelease.valid <= release.valid;
      tagRelease.data.tag <= releaseTag;
      final tagCancel = ReadyAndValidInterface(TagCancel(tagWidth: tagWidth));
      tagCancel.valid <= cancelValid;
      tagCancel.data.tag <= cancelTag;
      tagCancel.data.reason <= Const(0, width: tagCancel.data.reason.width);
      final owner = TaggedLifecycleTracker(
        clk: clk,
        reset: reset,
        allocation: writes.first,
        cancel: tagCancel,
        cancellationMask: cancelMask,
        release: tagRelease,
        lookupTag: lookup,
        capacity: capacity,
      );
      occupied = owner.liveTags;
      canceled = owner.canceledTags;
      count = owner.liveCount;
      lookupLive = owner.lookupLive;
      lookupCanceled = owner.lookupCanceled;
      data = owner.lookupData;
    } else if (kind == _OwnerKind.multi) {
      final owner = ReadyValidMultiLifecycleTracker(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        allocations: writes,
        cancellationMask: cancelMask,
        releaseMask: release,
        lookupTags: [lookup],
        capacity: capacity,
      );
      occupied = owner.liveTags;
      canceled = owner.canceledTags;
      count = owner.liveCount;
      lookupLive = owner.lookupLive;
      lookupCanceled = owner.lookupCanceled;
      data = owner.lookupData.single;
    } else {
      final owner = ReadyValidMultiTaggedCompletionTable(
        clk: clk,
        reset: reset,
        writes: writes,
        releaseMask: release,
        cancellationMask: cancelMask,
        lookupTags: [lookup],
        capacity: capacity,
      );
      occupied = owner.occupiedTags;
      canceled = Const(0, width: capacity);
      count = owner.occupancy;
      lookupLive = owner.lookupValid;
      lookupCanceled = Const(0);
      data = owner.lookupData.single;
    }
    addOutput('occupied', width: capacity) <= occupied;
    addOutput('canceled', width: capacity) <= canceled;
    addOutput('count', width: count.width) <= count;
    addOutput('lookupLive') <= lookupLive;
    addOutput('lookupCanceled') <= lookupCanceled;
    addOutput('value', width: 8) <= data.data;
    addOutput('mask', width: 2) <= data.laneMask;
  }
}

Map<String, int> _idleStorageInputs(_OwnerKind kind) => {
      'clk': 0,
      'reset': 0,
      'quiesce': 0,
      'lookup': 0,
      'releaseValid': 0,
      'releaseMask': 0,
      'releaseTag': 0,
      'cancelMaskValid': 0,
      'cancelMask': 0,
      'cancelValid': 0,
      'cancelTag': 0,
      for (var lane = 0;
          lane < (kind == _OwnerKind.scalar ? 1 : 2);
          lane++) ...{
        'writeValid$lane': 0,
        'writeTag$lane': 0,
        'writeValue$lane': 0,
        'writeMask$lane': 0,
      },
    };

List<Vector> _storageVectors(_OwnerKind kind, int capacity, int tagWidth) {
  final writeCount = kind == _OwnerKind.scalar ? 1 : 2;
  final idle = _idleStorageInputs(kind);
  final vectors = [
    Vector({...idle, 'reset': 1}, {}),
    Vector({...idle, 'reset': 1, 'clk': 1}, {}),
  ];
  var occupied = 0;
  var canceled = 0;
  var values = List.filled(capacity, 0);
  var masks = List.filled(capacity, 0);
  void cycle(Map<String, int> changes) {
    final input = {...idle, ...changes};
    final lookup = input['lookup']!;
    final inRange = lookup < capacity;
    final selected = inRange
        ? lookup
        : kind == _OwnerKind.completion
            ? capacity - 1
            : null;
    final live = inRange && (occupied & (1 << lookup)) != 0;
    vectors
      ..add(Vector(input, {
        'occupied': occupied,
        'canceled': canceled,
        'count': [
          for (var tag = 0; tag < capacity; tag++)
            if ((occupied & (1 << tag)) != 0) tag,
        ].length,
        'lookupLive': live ? 1 : 0,
        'lookupCanceled': live && (canceled & (1 << lookup)) != 0 ? 1 : 0,
        'value': selected == null ? 0 : values[selected],
        'mask': selected == null ? 0 : masks[selected],
      }))
      ..add(Vector({...input, 'clk': 1}, {}));
    final released = input['releaseValid'] == 0
        ? 0
        : kind == _OwnerKind.scalar
            ? occupied & (1 << input['releaseTag']!)
            : input['releaseMask']!;
    var nextOccupied = occupied & ~released;
    var nextCanceled = canceled & ~released;
    var allocated = 0;
    for (var lane = 0; lane < writeCount; lane++) {
      final tag = input['writeTag$lane']!;
      if (input['writeValid$lane'] != 0 &&
          tag < capacity &&
          !(kind == _OwnerKind.multi && input['quiesce'] != 0)) {
        final bit = 1 << tag;
        allocated |= bit;
        nextOccupied |= bit;
        nextCanceled &= ~bit;
        values[tag] = input['writeValue$lane']!;
        masks[tag] = input['writeMask$lane']!;
      }
    }
    final cancellation =
        input['cancelMaskValid'] == 0 ? 0 : input['cancelMask']!;
    if (kind == _OwnerKind.scalar) {
      nextCanceled |= cancellation & occupied;
      if (input['cancelValid'] != 0) {
        nextCanceled |= (1 << input['cancelTag']!) & (occupied | allocated);
      }
    } else if (kind == _OwnerKind.multi) {
      nextCanceled |= cancellation & nextOccupied;
    } else {
      nextOccupied &= ~cancellation;
    }
    occupied = nextOccupied;
    canceled = nextCanceled;
    if (input['reset'] != 0) {
      occupied = 0;
      canceled = 0;
      values = List.filled(capacity, 0);
      masks = List.filled(capacity, 0);
    }
  }

  for (var tag = 0; tag < capacity; tag++) {
    cycle({
      'lookup': tag,
      'writeValid0': 1,
      'writeTag0': tag,
      'writeValue0': 10 + tag,
      'writeMask0': 1,
    });
  }
  expect(occupied, (1 << capacity) - 1);
  cycle({'lookup': capacity - 1});
  cycle({
    'releaseValid': 1,
    'releaseMask': 1,
    'writeValid0': 1,
    'writeValue0': 80,
    'writeMask0': 2,
    if (writeCount > 1) ...{
      'writeValid1': 1,
      'writeValue1': 90,
      'writeMask1': 3,
    },
    'cancelMaskValid': 1,
    'cancelMask': 1,
  });
  cycle({});
  cycle({'releaseValid': 1, 'releaseMask': 1, 'cancelValid': 1});
  cycle({
    'writeValid0': 1,
    'writeValue0': 100,
    'writeMask0': 1,
    'cancelMaskValid': 1,
    'cancelMask': 1,
  });
  cycle({});
  cycle({
    'quiesce': 1,
    'writeValid0': 1,
    'writeValue0': 120,
    'writeMask0': 2,
  });
  cycle({'lookup': capacity - 1});
  cycle({
    'lookup': (1 << tagWidth) - 1,
    'writeValid0': 1,
    'writeTag0': (1 << tagWidth) - 1,
    'writeValue0': 140,
    'writeMask0': 3,
  });
  cycle({'lookup': (1 << tagWidth) - 1});
  cycle({'reset': 1});
  cycle({});
  return vectors;
}

void main() {
  tearDown(Simulator.reset);

  // Preserve each owner's distinct cancellation and invalid-lookup behavior
  // while checking that typed metadata remains registered across reuse.
  for (final kind in _OwnerKind.values) {
    // A wholly unknown payload remains unknown across the shared storage.
    test('${kind.name} storage propagates unknown payloads', () async {
      final harness = _TaggedStorageHarness(kind, 2, 2);
      await harness.build();
      final idle = _idleStorageInputs(kind);
      final value = LogicValue.filled(8, LogicValue.x);
      final mask = LogicValue.filled(2, LogicValue.x);
      final write = {
        ...idle,
        'writeValid0': 1,
        'writeValue0': value,
        'writeMask0': mask,
      };
      final vectors = [
        Vector({...idle, 'reset': 1}, {}),
        Vector({...idle, 'reset': 1, 'clk': 1}, {}),
        Vector(write, {'value': 0, 'mask': 0}),
        Vector({...write, 'clk': 1}, {}),
        Vector(idle, {'value': value, 'mask': mask, 'lookupLive': 1}),
      ];
      await SimCompare.checkFunctionalVector(harness, vectors);
      checkIverilogVector(harness, vectors);
    });
    for (final capacity in [1, 2, 3, 4]) {
      test('${kind.name} typed storage contract C$capacity', () async {
        final tagWidth = max(1, capacity.log2Ceil) + 1;
        final harness = _TaggedStorageHarness(kind, capacity, tagWidth);
        await harness.build();
        final vectors = _storageVectors(kind, capacity, tagWidth);
        await SimCompare.checkFunctionalVector(harness, vectors);
        checkIverilogVector(harness, vectors);
      });
    }
  }
}
