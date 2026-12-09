// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// store_set_predictor.dart
// Store Set identity and last-store dependency prediction.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';

/// Assigns or invalidates one instruction's Store Set identity.
class StoreSetAssignment extends LogicStructure {
  /// Direct-index instruction signature.
  Logic get instruction => elements[0];

  /// Store Set identity assigned to [instruction].
  Logic get setId => elements[1];

  /// High to invalidate the instruction mapping.
  Logic get invalidate => elements[2];

  /// Width of [instruction].
  final int instructionWidth;

  /// Width of [setId].
  final int setIdWidth;

  /// Creates a Store Set assignment.
  StoreSetAssignment({
    required this.instructionWidth,
    required this.setIdWidth,
    String? name,
  }) : super([
          Logic(name: 'instruction', width: instructionWidth),
          Logic(name: 'setId', width: setIdWidth),
          Logic(name: 'invalidate'),
        ], name: name ?? 'store_set_assignment') {
    if (instructionWidth < 1 || setIdWidth < 1) {
      throw ArgumentError('Store Set identifier widths must be positive.');
    }
  }

  StoreSetAssignment._clone(LogicStructure original, this.instructionWidth,
      this.setIdWidth, String? name)
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  StoreSetAssignment clone({String? name}) =>
      StoreSetAssignment._clone(this, instructionWidth, setIdWidth, name);
}

/// Updates or releases the youngest store retained for one Store Set.
class StoreSetLastStore extends LogicStructure {
  /// Store Set identity.
  Logic get setId => elements[0];

  /// Store queue or ordered-window tag.
  Logic get storeTag => elements[1];

  /// Width of [setId].
  final int setIdWidth;

  /// Width of [storeTag].
  final int storeTagWidth;

  /// Creates a last-store update or release.
  StoreSetLastStore({
    required this.setIdWidth,
    required this.storeTagWidth,
    String? name,
  }) : super([
          Logic(name: 'setId', width: setIdWidth),
          Logic(name: 'storeTag', width: storeTagWidth),
        ], name: name ?? 'store_set_last_store') {
    if (setIdWidth < 1 || storeTagWidth < 1) {
      throw ArgumentError('Store Set and store-tag widths must be positive.');
    }
  }

  StoreSetLastStore._clone(LogicStructure original, this.setIdWidth,
      this.storeTagWidth, String? name)
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  StoreSetLastStore clone({String? name}) =>
      StoreSetLastStore._clone(this, setIdWidth, storeTagWidth, name);
}

/// Predicts the youngest unresolved store dependency for an instruction.
///
/// The instruction-to-set table corresponds to an SSIT. The set-to-store table
/// corresponds to an LFST. Assignment, set allocation, hashing, and
/// violation-driven set merging remain external policy.
///
/// Accepted assignments and last-store updates bypass to the lookup in the
/// same cycle. A release clears an LFST entry only when both set and store tag
/// match, preventing an older store from erasing a newer dependency. A
/// same-cycle update has final priority over release.
class StoreSetPredictor extends Module {
  /// Number of direct-index instruction signatures.
  final int instructionCount;

  /// Number of Store Set identities.
  final int setCount;

  /// Stream assigning or invalidating instruction mappings.
  late final ReadyValidInterface<StoreSetAssignment> assignment;

  /// Stream recording the youngest store for a set.
  late final ReadyValidInterface<StoreSetLastStore> lastStoreUpdate;

  /// Stream releasing a matching store from a set.
  late final ReadyValidInterface<StoreSetLastStore> lastStoreRelease;

  /// High when the lookup instruction has a Store Set mapping.
  Logic get lookupSetValid => output('lookupSetValid');

  /// Store Set identity selected by the lookup.
  Logic get lookupSetId => output('lookupSetId');

  /// High when the selected Store Set has an unresolved store.
  Logic get dependencyValid => output('dependencyValid');

  /// Youngest unresolved store tag for the selected Store Set.
  Logic get dependencyStoreTag => output('dependencyStoreTag');

  /// High when the lookup instruction is outside the direct-index table.
  Logic get invalidLookupInstruction => output('invalidLookupInstruction');

  /// High when an offered assignment is outside the configured tables.
  Logic get invalidAssignment => output('invalidAssignment');

  /// High when an offered last-store update has an invalid set.
  Logic get invalidLastStoreUpdate => output('invalidLastStoreUpdate');

  /// High when an offered last-store release has an invalid set.
  Logic get invalidLastStoreRelease => output('invalidLastStoreRelease');

  /// High when an accepted release does not match the current youngest store.
  Logic get lastStoreReleaseMismatch => output('lastStoreReleaseMismatch');

  /// Creates a Store Set dependency predictor.
  StoreSetPredictor({
    required Logic clk,
    required Logic reset,
    required Logic lookupInstruction,
    required ReadyValidInterface<StoreSetAssignment> assignment,
    required ReadyValidInterface<StoreSetLastStore> lastStoreUpdate,
    required ReadyValidInterface<StoreSetLastStore> lastStoreRelease,
    required this.instructionCount,
    required this.setCount,
    super.name = 'store_set_predictor',
  }) : super(
          definitionName: 'StoreSetPredictor_I${instructionCount}_'
              'S${setCount}_T${lastStoreUpdate.data.storeTagWidth}',
        ) {
    if (instructionCount < 1 || setCount < 1) {
      throw ArgumentError('Store Set table capacities must be positive.');
    }
    final instructionWidth = max(1, instructionCount.log2Ceil);
    final setIdWidth = max(1, setCount.log2Ceil);
    if (lookupInstruction.width < instructionWidth ||
        assignment.data.instructionWidth != lookupInstruction.width ||
        assignment.data.setIdWidth < setIdWidth ||
        lastStoreUpdate.data.setIdWidth != assignment.data.setIdWidth ||
        lastStoreRelease.data.setIdWidth != assignment.data.setIdWidth ||
        lastStoreRelease.data.storeTagWidth !=
            lastStoreUpdate.data.storeTagWidth) {
      throw ArgumentError('Store Set lookup and update shapes must match.');
    }
    for (final interface in [assignment, lastStoreUpdate, lastStoreRelease]) {
      interface.requireProviderComposableWith(ReadyValidContract.readyAndValid,
          consumerName: name);
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localLookup = addInput('lookupInstruction', lookupInstruction,
        width: lookupInstruction.width);
    this.assignment = addPairInterface(assignment, PairRole.consumer,
        uniquify: (original) => 'assignment_$original');
    this.lastStoreUpdate = addPairInterface(lastStoreUpdate, PairRole.consumer,
        uniquify: (original) => 'last_store_update_$original');
    this.lastStoreRelease = addPairInterface(
        lastStoreRelease, PairRole.consumer,
        uniquify: (original) => 'last_store_release_$original');
    for (final interface in [
      this.assignment,
      this.lastStoreUpdate,
      this.lastStoreRelease
    ]) {
      interface.ready <= Const(1);
    }

    addOutput('lookupSetValid');
    addOutput('lookupSetId', width: assignment.data.setIdWidth);
    addOutput('dependencyValid');
    addOutput('dependencyStoreTag', width: lastStoreUpdate.data.storeTagWidth);
    addOutput('invalidLookupInstruction');
    addOutput('invalidAssignment');
    addOutput('invalidLastStoreUpdate');
    addOutput('invalidLastStoreRelease');
    addOutput('lastStoreReleaseMismatch');

    final mappingsValid = [
      for (var index = 0; index < instructionCount; index++)
        Logic(name: '${name}_mapping_valid_$index')
    ];
    final mappingSetIds = [
      for (var index = 0; index < instructionCount; index++)
        Logic(
            name: '${name}_mapping_set_$index',
            width: assignment.data.setIdWidth)
    ];
    final lastStoresValid = [
      for (var set = 0; set < setCount; set++)
        Logic(name: '${name}_last_store_valid_$set')
    ];
    final lastStoreTags = [
      for (var set = 0; set < setCount; set++)
        Logic(
            name: '${name}_last_store_tag_$set',
            width: lastStoreUpdate.data.storeTagWidth)
    ];

    Logic inRange(Logic value, int count, String operation) =>
        count == (1 << value.width)
            ? Const(1)
            : value
                .lt(Const(count, width: value.width))
                .named('${name}_${operation}_in_range');

    final lookupInRange =
        inRange(localLookup, instructionCount, 'lookup_instruction');
    final assignmentInstructionInRange = inRange(
        this.assignment.data.instruction, instructionCount, 'assignment');
    final assignmentSetInRange =
        inRange(this.assignment.data.setId, setCount, 'assignment_set');
    final updateSetInRange =
        inRange(this.lastStoreUpdate.data.setId, setCount, 'update_set');
    final releaseSetInRange =
        inRange(this.lastStoreRelease.data.setId, setCount, 'release_set');

    Logic mappedValid = Const(0);
    Logic mappedSet = Const(0, width: assignment.data.setIdWidth);
    for (var index = 0; index < instructionCount; index++) {
      final matches = localLookup.eq(index);
      mappedValid = mux(matches, mappingsValid[index], mappedValid);
      mappedSet = mux(matches, mappingSetIds[index], mappedSet);
    }
    final assignmentBypass = this.assignment.accepted &
        assignmentInstructionInRange &
        this.assignment.data.instruction.eq(localLookup);
    mappedValid = mux(assignmentBypass,
        ~this.assignment.data.invalidate & assignmentSetInRange, mappedValid);
    mappedSet = mux(assignmentBypass, this.assignment.data.setId, mappedSet);

    Logic predictedValid = Const(0);
    Logic predictedTag = Const(0, width: lastStoreUpdate.data.storeTagWidth);
    for (var set = 0; set < setCount; set++) {
      final matches = mappedSet.eq(set);
      predictedValid = mux(matches, lastStoresValid[set], predictedValid);
      predictedTag = mux(matches, lastStoreTags[set], predictedTag);
    }
    final matchingRelease = this.lastStoreRelease.accepted &
        releaseSetInRange &
        this.lastStoreRelease.data.setId.eq(mappedSet) &
        this.lastStoreRelease.data.storeTag.eq(predictedTag);
    predictedValid = mux(matchingRelease, Const(0), predictedValid);
    final matchingUpdate = this.lastStoreUpdate.accepted &
        updateSetInRange &
        this.lastStoreUpdate.data.setId.eq(mappedSet);
    predictedValid = mux(matchingUpdate, Const(1), predictedValid);
    predictedTag =
        mux(matchingUpdate, this.lastStoreUpdate.data.storeTag, predictedTag);

    lookupSetValid <= lookupInRange & mappedValid;
    lookupSetId <= mappedSet;
    dependencyValid <= lookupInRange & mappedValid & predictedValid;
    dependencyStoreTag <= predictedTag;
    invalidLookupInstruction <= ~lookupInRange;
    invalidAssignment <=
        this.assignment.valid &
            (~assignmentInstructionInRange |
                (~this.assignment.data.invalidate & ~assignmentSetInRange));
    invalidLastStoreUpdate <= this.lastStoreUpdate.valid & ~updateSetInRange;
    invalidLastStoreRelease <= this.lastStoreRelease.valid & ~releaseSetInRange;

    Logic currentReleaseValid = Const(0);
    Logic currentReleaseTag =
        Const(0, width: lastStoreRelease.data.storeTagWidth);
    for (var set = 0; set < setCount; set++) {
      final matches = this.lastStoreRelease.data.setId.eq(set);
      currentReleaseValid =
          mux(matches, lastStoresValid[set], currentReleaseValid);
      currentReleaseTag = mux(matches, lastStoreTags[set], currentReleaseTag);
    }
    lastStoreReleaseMismatch <=
        this.lastStoreRelease.accepted &
            releaseSetInRange &
            (~currentReleaseValid |
                currentReleaseTag.neq(this.lastStoreRelease.data.storeTag));

    Sequential(localClk, reset: localReset, resetValues: {
      for (final valid in mappingsValid) valid: 0,
      for (final setId in mappingSetIds) setId: 0,
      for (final valid in lastStoresValid) valid: 0,
      for (final tag in lastStoreTags) tag: 0,
    }, [
      for (var index = 0; index < instructionCount; index++)
        If(
            this.assignment.accepted &
                assignmentInstructionInRange &
                this.assignment.data.instruction.eq(index),
            then: [
              mappingsValid[index] <
                  ~this.assignment.data.invalidate & assignmentSetInRange,
              mappingSetIds[index] < this.assignment.data.setId,
            ]),
      for (var set = 0; set < setCount; set++) ...[
        If(
            this.lastStoreRelease.accepted &
                releaseSetInRange &
                this.lastStoreRelease.data.setId.eq(set) &
                lastStoresValid[set] &
                lastStoreTags[set].eq(this.lastStoreRelease.data.storeTag),
            then: [lastStoresValid[set] < 0]),
        If(
            this.lastStoreUpdate.accepted &
                updateSetInRange &
                this.lastStoreUpdate.data.setId.eq(set),
            then: [
              lastStoresValid[set] < 1,
              lastStoreTags[set] < this.lastStoreUpdate.data.storeTag,
            ]),
      ],
    ]);
  }
}
