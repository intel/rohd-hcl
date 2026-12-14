// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// grouped_completion_tracker.dart
// Mergeable direct-index per-uop completion state.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/completion/grouped_completion_tracker_core.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Completion, exception, and flush state for one compressed group.
class GroupedCompletionStatus extends LogicStructure {
  /// One completion bit per possible uop.
  Logic get completedMask => elements[0];

  /// One exception bit per possible uop.
  Logic get exceptionMask => elements[1];

  /// One flush or redirect bit per possible uop.
  Logic get flushMask => elements[2];

  /// Maximum uops represented by one group.
  final int maxUops;

  /// Creates grouped completion status.
  GroupedCompletionStatus({required this.maxUops, String? name})
      : super([
          Logic(name: 'completedMask', width: maxUops),
          Logic(name: 'exceptionMask', width: maxUops),
          Logic(name: 'flushMask', width: maxUops),
        ], name: name ?? 'grouped_completion_status') {
    if (maxUops < 1) {
      throw ArgumentError.value(maxUops, 'maxUops', 'Must be positive.');
    }
  }

  GroupedCompletionStatus._clone(
      LogicStructure original, this.maxUops, String? name)
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  GroupedCompletionStatus clone({String? name}) =>
      GroupedCompletionStatus._clone(this, maxUops, name);
}

/// One mergeable uop-status update for a compressed group.
class GroupedCompletionUpdate extends LogicStructure {
  /// Direct-index compressed group identity.
  Logic get groupTag => elements[0];

  /// Uop position within the group.
  Logic get uopIndex => elements[1];

  /// High to mark the uop complete.
  Logic get completed => elements[2];

  /// High to mark the uop as carrying an exception.
  Logic get exception => elements[3];

  /// High to mark the uop as causing a flush or redirect.
  Logic get flush => elements[4];

  /// Width of [groupTag].
  final int groupTagWidth;

  /// Maximum uops represented by one group.
  final int maxUops;

  /// Creates one grouped completion update.
  GroupedCompletionUpdate({
    required this.groupTagWidth,
    required this.maxUops,
    String? name,
  }) : super([
          Logic(name: 'groupTag', width: groupTagWidth),
          Logic(name: 'uopIndex', width: max(1, maxUops.log2Ceil)),
          Logic(name: 'completed'),
          Logic(name: 'exception'),
          Logic(name: 'flush'),
        ], name: name ?? 'grouped_completion_update') {
    if (groupTagWidth < 1 || maxUops < 1) {
      throw ArgumentError('Grouped completion widths must be positive.');
    }
  }

  GroupedCompletionUpdate._clone(
      LogicStructure original, this.groupTagWidth, this.maxUops, String? name)
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  GroupedCompletionUpdate clone({String? name}) =>
      GroupedCompletionUpdate._clone(this, groupTagWidth, maxUops, name);
}

/// Ready/valid shell for [GroupedCompletionTracker].
///
/// Every boundary is always ready. Accepted release-mask bits clear existing
/// groups first. Ordered allocations then create empty groups. Ordered update
/// lanes merge their completion, exception, and flush bits. Accepted
/// cancellation-mask bits clear state last. This supports same-cycle
/// retirement and tag reuse, allocation-to-writeback bypass, and recovery
/// winning over concurrent stale completion. Updates with no live target
/// after release and allocation are reported without changing state.
///
/// Lookup reflects registered state without same-cycle update bypass.
/// {@category Flow Control}
class ReadyValidGroupedCompletionTracker extends Module {
  /// Number of directly indexed compressed groups.
  final int capacity;

  /// Maximum uops represented by one group.
  final int maxUops;

  /// Width required to identify every group.
  final int tagWidth;

  /// Ordered streams allocating empty group state.
  late final List<ReadyValidInterface<Logic>> allocations;

  /// Ordered streams merging uop completion state.
  late final List<ReadyValidInterface<GroupedCompletionUpdate>> updates;

  /// Transaction releasing selected groups.
  late final ReadyValidInterface<Logic> releaseMask;

  /// Transaction canceling selected groups after updates.
  late final ReadyValidInterface<Logic> cancellationMask;

  /// Registered state for every direct-index group.
  late final List<GroupedCompletionStatus> entryStatus;

  /// Registered state selected by each lookup tag.
  late final List<GroupedCompletionStatus> lookupStatus;

  /// One registered occupancy bit per group.
  Logic get occupiedTags => output('occupiedTags');

  /// One valid result per lookup port.
  Logic get lookupValid => output('lookupValid');

  /// One bit per accepted out-of-range allocation.
  Logic get invalidAllocations => output('invalidAllocations');

  /// One bit per accepted allocation replacing live or earlier-lane state.
  Logic get duplicateAllocations => output('duplicateAllocations');

  /// One bit per accepted update with an out-of-range group tag.
  Logic get invalidUpdateTags => output('invalidUpdateTags');

  /// One bit per accepted update with an out-of-range uop index.
  Logic get invalidUpdateUops => output('invalidUpdateUops');

  /// One bit per valid update targeting no post-allocation group.
  Logic get updateUnallocated => output('updateUnallocated');

  /// Requested release bits without registered state.
  Logic get releaseUnoccupiedMask => output('releaseUnoccupiedMask');

  /// Requested cancellation bits without post-update state.
  Logic get cancelUnoccupiedMask => output('cancelUnoccupiedMask');

  /// One bit per out-of-range lookup tag.
  Logic get invalidLookups => output('invalidLookups');

  /// Creates a grouped completion tracker.
  ReadyValidGroupedCompletionTracker({
    required Logic clk,
    required Logic reset,
    required List<ReadyValidInterface<Logic>> allocations,
    required List<ReadyValidInterface<GroupedCompletionUpdate>> updates,
    required ReadyValidInterface<Logic> releaseMask,
    required ReadyValidInterface<Logic> cancellationMask,
    required List<Logic> lookupTags,
    required this.capacity,
    required this.maxUops,
    super.name = 'ready_valid_grouped_completion_tracker',
  })  : tagWidth = max(1, capacity.log2Ceil),
        super(
          definitionName: 'ReadyValidGroupedCompletionTracker_'
              'C${capacity}_U${maxUops}_A${allocations.length}_'
              'W${updates.length}_Q${lookupTags.length}',
        ) {
    for (final interface in [
      ...allocations,
      ...updates,
      releaseMask,
      cancellationMask,
    ]) {
      interface.requireProviderComposableWith(ReadyValidContract.readyAndValid,
          consumerName: name);
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.allocations = [
      for (var lane = 0; lane < allocations.length; lane++)
        addPairInterface(allocations[lane], PairRole.consumer,
            uniquify: (original) => 'allocation_${lane}_$original')
    ];
    this.updates = [
      for (var lane = 0; lane < updates.length; lane++)
        addPairInterface(updates[lane], PairRole.consumer,
            uniquify: (original) => 'update_${lane}_$original')
    ];
    this.releaseMask = addPairInterface(releaseMask, PairRole.consumer,
        uniquify: (original) => 'release_$original');
    this.cancellationMask = addPairInterface(
        cancellationMask, PairRole.consumer,
        uniquify: (original) => 'cancellation_$original');
    // The core validates the geometry of every port, including these widths.
    final localLookupTags = [
      for (var port = 0; port < lookupTags.length; port++)
        addInput('lookupTag$port', lookupTags[port],
            width: lookupTags[port].width)
    ];

    final allocate = [
      for (var lane = 0; lane < allocations.length; lane++)
        Logic(name: '${name}_allocate_$lane')
    ];
    final allocationTags = [
      for (final stream in this.allocations) cloneInterfacePayload(stream.data)
    ];
    final update = [
      for (var lane = 0; lane < updates.length; lane++)
        Logic(name: '${name}_update_$lane')
    ];
    final updateData = [
      for (final stream in this.updates) cloneTypedPayload(stream.data)
    ];
    final release = Logic(name: '${name}_release');
    final releaseBits = cloneInterfacePayload(this.releaseMask.data);
    final cancel = Logic(name: '${name}_cancel');
    final cancellationBits = cloneInterfacePayload(this.cancellationMask.data);
    final core = GroupedCompletionTracker(
      clk: localClk,
      reset: localReset,
      allocate: allocate,
      allocationTags: allocationTags,
      update: update,
      updateData: updateData,
      releaseGroups: release,
      releaseMask: releaseBits,
      cancelGroups: cancel,
      cancellationMask: cancellationBits,
      lookupTags: localLookupTags,
      capacity: capacity,
      maxUops: maxUops,
      name: '${name}_core',
    );

    // The core takes every offered action, so each boundary is always ready.
    final maskIngress = ReadyValidIngressAttachmentPolicy<Logic>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    );
    final allocationIngress = ReadyValidIngressAttachmentPolicy<Logic>(
      supportsSameCycleReplacement: true,
      coreGatesAccept: true,
    );
    final updateIngress =
        ReadyValidIngressAttachmentPolicy<GroupedCompletionUpdate>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    );
    for (var lane = 0; lane < allocations.length; lane++) {
      allocationIngress.attach(
        upstream: this.allocations[lane],
        canAccept: Const(1),
        accept: allocate[lane],
        payload: allocationTags[lane],
      );
    }
    for (var lane = 0; lane < updates.length; lane++) {
      updateIngress.attach(
        upstream: this.updates[lane],
        canAccept: Const(1),
        accept: update[lane],
        payload: updateData[lane],
      );
    }
    maskIngress
      ..attach(
        upstream: this.releaseMask,
        canAccept: Const(1),
        accept: release,
        payload: releaseBits,
      )
      ..attach(
        upstream: this.cancellationMask,
        canAccept: Const(1),
        accept: cancel,
        payload: cancellationBits,
      );

    addOutput('occupiedTags', width: capacity) <= core.occupiedTags;
    addOutput('lookupValid', width: lookupTags.length) <= core.lookupValid;
    addOutput('invalidAllocations', width: allocations.length) <=
        core.invalidAllocations;
    addOutput('duplicateAllocations', width: allocations.length) <=
        core.duplicateAllocations;
    addOutput('invalidUpdateTags', width: updates.length) <=
        core.invalidUpdateTags;
    addOutput('invalidUpdateUops', width: updates.length) <=
        core.invalidUpdateUops;
    addOutput('updateUnallocated', width: updates.length) <=
        core.updateUnallocated;
    addOutput('releaseUnoccupiedMask', width: capacity) <=
        core.releaseUnoccupiedMask;
    addOutput('cancelUnoccupiedMask', width: capacity) <=
        core.cancelUnoccupiedMask;
    addOutput('invalidLookups', width: lookupTags.length) <=
        core.invalidLookups;
    entryStatus = [
      for (var tag = 0; tag < capacity; tag++)
        addTypedPayloadOutput(this, 'entryStatus$tag', core.entryStatus[tag])
          ..gets(core.entryStatus[tag])
    ];
    lookupStatus = [
      for (var port = 0; port < lookupTags.length; port++)
        addTypedPayloadOutput(
            this, 'lookupStatus$port', core.lookupStatus[port])
          ..gets(core.lookupStatus[port])
    ];
  }
}
