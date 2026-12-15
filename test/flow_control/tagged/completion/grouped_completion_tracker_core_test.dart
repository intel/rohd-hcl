// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// grouped_completion_tracker_core_test.dart
// Tests direct and ready/valid grouped completion actions.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart' show checkIverilogVector;
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/completion/grouped_completion_tracker.dart';
import 'package:rohd_hcl/src/flow_control/tagged/completion/grouped_completion_tracker_core.dart';
import 'package:test/test.dart';

const _capacity = 3;
const _maxUops = 3;
const _tagWidth = 2;
const _lanes = 2;

class _TrackerHarness extends Module {
  _TrackerHarness({required bool readyValid}) {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final allocate = [
      for (var lane = 0; lane < _lanes; lane++)
        addInput('allocate$lane', Logic())
    ];
    final allocationTags = [
      for (var lane = 0; lane < _lanes; lane++)
        addInput('allocationTag$lane', Logic(width: _tagWidth),
            width: _tagWidth)
    ];
    final update = [
      for (var lane = 0; lane < _lanes; lane++) addInput('update$lane', Logic())
    ];
    final updateData = <GroupedCompletionUpdate>[];
    for (var lane = 0; lane < _lanes; lane++) {
      // Bit 0 completes the uop, bit 1 marks an exception, bit 2 a flush.
      final flags = addInput('updateFlags$lane', Logic(width: 3), width: 3);
      final data =
          GroupedCompletionUpdate(groupTagWidth: _tagWidth, maxUops: _maxUops);
      data.groupTag <=
          addInput('updateTag$lane', Logic(width: _tagWidth), width: _tagWidth);
      data.uopIndex <= addInput('updateUop$lane', Logic(width: 2), width: 2);
      data.completed <= flags[0];
      data.exception <= flags[1];
      data.flush <= flags[2];
      updateData.add(data);
    }
    final releaseGroups = addInput('releaseGroups', Logic());
    final releaseMask =
        addInput('releaseMask', Logic(width: _capacity), width: _capacity);
    final cancelGroups = addInput('cancelGroups', Logic());
    final cancellationMask =
        addInput('cancellationMask', Logic(width: _capacity), width: _capacity);
    final lookupTag =
        addInput('lookupTag', Logic(width: _tagWidth), width: _tagWidth);

    final Module tracker;
    final List<GroupedCompletionStatus> entryStatus;
    final GroupedCompletionStatus lookupStatus;
    final Logic ready;
    if (readyValid) {
      final allocations = [
        for (var lane = 0; lane < _lanes; lane++)
          ReadyAndValidInterface(allocationTags[lane])
            ..valid.gets(allocate[lane])
      ];
      final updates = [
        for (var lane = 0; lane < _lanes; lane++)
          ReadyAndValidInterface(updateData[lane])..valid.gets(update[lane])
      ];
      final release = ReadyAndValidInterface(releaseMask)
        ..valid.gets(releaseGroups);
      final cancel = ReadyAndValidInterface(cancellationMask)
        ..valid.gets(cancelGroups);
      final shell = ReadyValidGroupedCompletionTracker(
        clk: clk,
        reset: reset,
        allocations: allocations,
        updates: updates,
        releaseMask: release,
        cancellationMask: cancel,
        lookupTags: [lookupTag],
        capacity: _capacity,
        maxUops: _maxUops,
      );
      tracker = shell;
      entryStatus = shell.entryStatus;
      lookupStatus = shell.lookupStatus.first;
      ready = [
        for (final stream in [...allocations, ...updates, release, cancel])
          stream.ready
      ].concat().and();
    } else {
      final core = GroupedCompletionTracker(
        clk: clk,
        reset: reset,
        allocate: allocate,
        allocationTags: allocationTags,
        update: update,
        updateData: updateData,
        releaseGroups: releaseGroups,
        releaseMask: releaseMask,
        cancelGroups: cancelGroups,
        cancellationMask: cancellationMask,
        lookupTags: [lookupTag],
        capacity: _capacity,
        maxUops: _maxUops,
      );
      tracker = core;
      entryStatus = core.entryStatus;
      lookupStatus = core.lookupStatus.first;
      // The core has no admission conditions for a shell to forward.
      ready = Const(1);
    }

    addOutput('ready') <= ready;
    for (var tag = 0; tag < _capacity; tag++) {
      addOutput('entry$tag', width: entryStatus[tag].width) <=
          entryStatus[tag].packed;
    }
    addOutput('lookup', width: lookupStatus.width) <= lookupStatus.packed;
    for (final name in [
      'occupiedTags',
      'lookupValid',
      'invalidAllocations',
      'duplicateAllocations',
      'invalidUpdateTags',
      'invalidUpdateUops',
      'updateUnallocated',
      'releaseUnoccupiedMask',
      'cancelUnoccupiedMask',
      'invalidLookups',
    ]) {
      final status = tracker.output(name);
      addOutput(name, width: status.width) <= status;
    }
  }
}

/// Packed [GroupedCompletionStatus] value for the given per-uop masks.
int _status({int completed = 0, int exception = 0, int flush = 0}) =>
    completed | (exception << _maxUops) | (flush << (2 * _maxUops));

void main() {
  tearDown(Simulator.reset);

  for (final readyValid in [false, true]) {
    final boundary = readyValid ? 'ready/valid' : 'direct actions';
    test('$boundary merge updates and order same-edge actions', () async {
      final dut = _TrackerHarness(readyValid: readyValid);
      await dut.build();
      final merged = _status(completed: 5, exception: 4);
      final reused = _status(completed: 2, flush: 2);
      final vectors = [
        Vector({
          'clk': 0,
          'reset': 1,
          'allocate0': 0,
          'allocationTag0': 0,
          'allocate1': 0,
          'allocationTag1': 0,
          'update0': 0,
          'updateTag0': 0,
          'updateUop0': 0,
          'updateFlags0': 0,
          'update1': 0,
          'updateTag1': 0,
          'updateUop1': 0,
          'updateFlags1': 0,
          'releaseGroups': 0,
          'releaseMask': 0,
          'cancelGroups': 0,
          'cancellationMask': 0,
          'lookupTag': 0,
        }, {}),
        Vector({'clk': 1}, {'occupiedTags': 0, 'lookupValid': 0, 'ready': 1}),
        // A same-edge allocation is visible to both update lanes, but a
        // lookup sees only registered state.
        Vector({
          'clk': 0,
          'reset': 0,
          'allocate0': 1,
          'allocationTag0': 2,
          'update0': 1,
          'updateTag0': 2,
          'updateFlags0': 1,
          'update1': 1,
          'updateTag1': 2,
          'updateUop1': 2,
          'updateFlags1': 3,
          'lookupTag': 2,
        }, {
          'ready': 1,
          'updateUnallocated': 0,
          'duplicateAllocations': 0,
          'lookupValid': 0,
        }),
        Vector({
          'clk': 1
        }, {
          'occupiedTags': 4,
          'lookupValid': 1,
          'lookup': merged,
          'entry2': merged,
        }),
        // Actions that are not offered ignore their payloads, even unknown.
        Vector({
          'clk': 0,
          'allocate0': 0,
          'allocationTag0': LogicValue.ofString('xx'),
          'update0': 0,
          'updateTag0': LogicValue.ofString('xx'),
          'updateFlags0': 7,
          'update1': 0,
          'releaseMask': 7,
          'cancellationMask': 7,
        }, {
          'invalidAllocations': 0,
          'invalidUpdateTags': 0,
          'updateUnallocated': 0,
          'releaseUnoccupiedMask': 0,
          'cancelUnoccupiedMask': 0,
        }),
        Vector({'clk': 1}, {'occupiedTags': 4, 'entry2': merged}),
        // Release, then allocation, then update: the tag is reused empty.
        Vector({
          'clk': 0,
          'releaseGroups': 1,
          'releaseMask': 4,
          'allocate0': 1,
          'allocationTag0': 2,
          'update0': 1,
          'updateTag0': 2,
          'updateUop0': 1,
          'updateFlags0': 5,
        }, {
          'duplicateAllocations': 0,
          'releaseUnoccupiedMask': 0,
          'updateUnallocated': 0,
        }),
        Vector({'clk': 1}, {'occupiedTags': 4, 'entry2': reused}),
        // A later allocation lane repeating a tag and an update to a group
        // that no allocation created are reported.
        Vector({
          'clk': 0,
          'releaseGroups': 0,
          'allocationTag0': 1,
          'allocate1': 1,
          'allocationTag1': 1,
          'updateTag0': 0,
          'updateUop0': 0,
          'updateFlags0': 7,
          'update1': 1,
          'updateFlags1': 2,
          'lookupTag': 0,
        }, {
          'duplicateAllocations': 2,
          'updateUnallocated': 1,
        }),
        Vector({
          'clk': 1
        }, {
          'occupiedTags': 6,
          'entry0': 0,
          'entry1': 0,
          'entry2': _status(completed: 2, exception: 4, flush: 2),
          'lookupValid': 0,
          'lookup': 0,
        }),
        // The first tag and uop index beyond the configured range.
        Vector({
          'clk': 0,
          'allocationTag0': 3,
          'allocate1': 0,
          'updateTag0': 3,
          'updateUop1': 3,
          'updateFlags1': 1,
          'lookupTag': 3,
        }, {
          'invalidAllocations': 1,
          'invalidUpdateTags': 1,
          'invalidUpdateUops': 2,
          'invalidLookups': 1,
          'lookupValid': 0,
          'duplicateAllocations': 0,
          'updateUnallocated': 0,
        }),
        Vector({
          'clk': 1
        }, {
          'occupiedTags': 6,
          'entry2': _status(completed: 2, exception: 4, flush: 2),
        }),
        // Cancellation wins over a same-edge allocation and update.
        Vector({
          'clk': 0,
          'allocationTag0': 0,
          'updateTag0': 2,
          'update1': 0,
          'cancelGroups': 1,
          'cancellationMask': 5,
          'lookupTag': 2,
        }, {
          'invalidAllocations': 0,
          'cancelUnoccupiedMask': 0,
          'lookupValid': 1,
        }),
        Vector({
          'clk': 1
        }, {
          'occupiedTags': 2,
          'entry0': 0,
          'entry2': 0,
          'lookupValid': 0,
        }),
        // Release is judged against registered state, cancellation against
        // the state left by the earlier actions of the same edge.
        Vector({
          'clk': 0,
          'allocate0': 0,
          'update0': 0,
          'releaseGroups': 1,
          'releaseMask': 7,
          'cancellationMask': 6,
        }, {
          'releaseUnoccupiedMask': 5,
          'cancelUnoccupiedMask': 6,
        }),
        Vector({'clk': 1}, {'occupiedTags': 0}),
        Vector({
          'clk': 0,
          'releaseGroups': 0,
          'cancelGroups': 0,
          'allocate0': 1,
          'allocate1': 1,
          'allocationTag1': 2,
        }, {
          'duplicateAllocations': 0
        }),
        Vector({'clk': 1}, {'occupiedTags': 5}),
        Vector({'clk': 0, 'reset': 1, 'allocate0': 0, 'allocate1': 0}, {}),
        Vector({'clk': 1}, {'occupiedTags': 0, 'ready': 1}),
      ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      checkIverilogVector(dut, vectors);
    });
  }

  test('rejects ports that do not match the configured geometry', () {
    GroupedCompletionTracker core({int maskWidth = 4, int tagLanes = 1}) =>
        GroupedCompletionTracker(
          clk: Logic(),
          reset: Logic(),
          allocate: [Logic()],
          allocationTags: [
            for (var lane = 0; lane < tagLanes; lane++) Logic(width: 2)
          ],
          update: [Logic()],
          updateData: [GroupedCompletionUpdate(groupTagWidth: 2, maxUops: 2)],
          releaseGroups: Logic(),
          releaseMask: Logic(width: maskWidth),
          cancelGroups: Logic(),
          cancellationMask: Logic(width: 4),
          lookupTags: [Logic(width: 2)],
          capacity: 4,
          maxUops: 2,
        );
    expect(core, returnsNormally);
    expect(() => core(maskWidth: 3), throwsArgumentError);
    expect(() => core(tagLanes: 2), throwsArgumentError);

    // The shell reports the same fault through the core.
    expect(
        () => ReadyValidGroupedCompletionTracker(
              clk: Logic(),
              reset: Logic(),
              allocations: [ReadyAndValidInterface(Logic(width: 2))],
              updates: [
                ReadyAndValidInterface(
                    GroupedCompletionUpdate(groupTagWidth: 2, maxUops: 2))
              ],
              releaseMask: ReadyAndValidInterface(Logic(width: 4)),
              cancellationMask: ReadyAndValidInterface(Logic(width: 4)),
              lookupTags: [Logic(width: 3)],
              capacity: 4,
              maxUops: 2,
            ),
        throwsArgumentError);
  });
}
