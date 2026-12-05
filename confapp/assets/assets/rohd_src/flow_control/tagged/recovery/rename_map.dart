// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// rename_map.dart
// Multi-lane logical-to-physical mapping with ordered recovery.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/memory/storage/register_file_bank.dart';

String _renameMapDefinitionName(
        int logicalCount,
        int updateCount,
        int lookupCount,
        int physicalWidth,
        List<int> lookupUpdateCounts,
        bool hasProposedUpdates,
        bool hasParallelRestore,
        RegisterFileFunctor? storageImplementation) =>
    'RenameMap_L${logicalCount}_U${updateCount}_'
    'Q${lookupCount}_P${physicalWidth}_B${lookupUpdateCounts.join('_')}_'
    '${hasProposedUpdates ? 'Proposed' : 'Accepted'}'
    '${hasParallelRestore ? '_ParallelRestore' : ''}'
    '${storageImplementation == null ? '' : '_'}'
    '${storageImplementation?.identity ?? ''}';

/// Maps bounded logical identities to physical tags.
///
/// Accepted update lanes are applied from lowest to highest lane. Each
/// `stalePhysicalTags` value includes bypass from earlier visible lanes, and
/// combinational lookups include their configured visible update prefix. By
/// default, visibility means accepted updates. `proposedUpdateEnables` can
/// instead expose an irrevocable proposed bundle before downstream acceptance,
/// while registered state still changes only for accepted updates.
///
/// While `recoveryActive` is high, normal update lanes are backpressured and
/// only accepted [recovery] events may modify state. This explicitly excludes
/// forward rename traffic for the entire recovery walk, including cycles where
/// the recovery stream bubbles. An optional [parallelRestore] replaces every
/// mapping atomically and takes priority over streamed recovery.
/// {@category Flow Control}
class RenameMap extends Module implements StateTransactionCapabilityProvider {
  /// Number of logical identities.
  final int logicalCount;

  /// Width of logical indices.
  final int logicalTagWidth;

  /// Width of physical tags.
  final int physicalTagWidth;

  /// Number of ordered update lanes visible at each lookup port.
  ///
  /// A count of zero observes registered state. A count of one also observes
  /// update lane zero, and so on. This lets superscalar consumers observe only
  /// older lanes in their dispatch group.
  final List<int> lookupUpdateCounts;

  /// Ordered normal update lanes.
  late final List<ReadyValidInterface<RenameUpdate>> updates;

  /// Ordered recovery update stream.
  late final ReadyValidInterface<RecoveryEvent<Logic>> recovery;

  /// Optional atomic snapshot restore transaction.
  late final ReadyValidInterface<TypedLogicArray<Logic, LogicValue>>?
      parallelRestore;

  /// Mapping visible at each lookup port after same-cycle bypass.
  late final List<Logic> lookupPhysicalTags;

  /// Stale mapping replaced by each accepted update lane.
  late final List<Logic> stalePhysicalTags;

  /// Current registered mapping for each logical identity.
  late final List<Logic> mappings;

  @override
  StateTransactionCapabilities get stateTransactionCapabilities =>
      parallelRestore == null
          ? StateTransactionCapabilities.unsupported
          : StateTransactionCapabilities.quiescedHardwareRestore;

  /// Mapping after each accepted same-cycle update-lane prefix or recovery.
  ///
  /// Prefix zero observes registered state. Prefix `n` additionally observes
  /// accepted lanes zero through `n - 1`. Recovery overrides every prefix.
  late final List<List<Logic>> mappingsAfterUpdatePrefixes;

  /// Mapping after all accepted same-cycle updates or recovery.
  ///
  /// Later update lanes override earlier lanes. An accepted recovery event
  /// overrides every normal update because recovery excludes forward traffic.
  late final List<Logic> mappingsAfterUpdates;

  /// One invalid-logical-index indication per update lane.
  Logic get invalidUpdates => output('invalidUpdates');

  /// One invalid-logical-index indication per lookup port.
  Logic get invalidLookups => output('invalidLookups');

  /// High when an accepted recovery event has an invalid index.
  Logic get invalidRecovery => output('invalidRecovery');

  /// High when parallel and streamed recovery are offered together.
  Logic get conflictingRecovery => output('conflictingRecovery');

  /// Creates a multi-lane recoverable rename map.
  RenameMap({
    required Logic clk,
    required Logic reset,
    required List<ReadyValidInterface<RenameUpdate>> updates,
    required List<Logic> lookupLogicalTags,
    required Logic recoveryActive,
    required ReadyValidInterface<RecoveryEvent<Logic>> recovery,
    required this.logicalCount,
    ReadyValidInterface<TypedLogicArray<Logic, LogicValue>>? parallelRestore,
    List<int>? initialMappings,
    List<int>? lookupUpdateCounts,
    List<Logic>? proposedUpdateEnables,
    RegisterFileFunctor? storageImplementation,
    super.name = 'rename_map',
  })  : logicalTagWidth = updates.isEmpty
            ? recovery.data.indexWidth
            : updates.first.data.logicalTagWidth,
        physicalTagWidth = updates.isEmpty
            ? recovery.data.data.width
            : updates.first.data.physicalTagWidth,
        lookupUpdateCounts = lookupUpdateCounts ??
            List<int>.filled(lookupLogicalTags.length, updates.length),
        super(
          definitionName: _renameMapDefinitionName(
              logicalCount,
              updates.length,
              lookupLogicalTags.length,
              updates.isEmpty
                  ? recovery.data.data.width
                  : updates.first.data.physicalTagWidth,
              lookupUpdateCounts ??
                  List<int>.filled(lookupLogicalTags.length, updates.length),
              proposedUpdateEnables != null,
              parallelRestore != null,
              storageImplementation),
        ) {
    if (logicalCount < 1) {
      throw ArgumentError.value(
          logicalCount, 'logicalCount', 'Must be positive.');
    }
    if (updates.isEmpty || lookupLogicalTags.isEmpty) {
      throw ArgumentError(
          'At least one update lane and one lookup port are required.');
    }
    if (this.lookupUpdateCounts.length != lookupLogicalTags.length ||
        this
            .lookupUpdateCounts
            .any((count) => count < 0 || count > updates.length)) {
      throw ArgumentError(
          'Each lookup update count must select an update-lane prefix.');
    }
    if (proposedUpdateEnables != null &&
        (proposedUpdateEnables.length != updates.length ||
            proposedUpdateEnables.any((enable) => enable.width != 1))) {
      throw ArgumentError(
          'A one-bit proposed-update enable is required for every lane.');
    }
    final minimumLogicalWidth = max(1, logicalCount.log2Ceil);
    if (logicalTagWidth < minimumLogicalWidth ||
        updates.any((update) =>
            update.data.logicalTagWidth != logicalTagWidth ||
            update.data.physicalTagWidth != physicalTagWidth) ||
        lookupLogicalTags.any((lookup) => lookup.width != logicalTagWidth) ||
        recovery.data.indexWidth != logicalTagWidth ||
        recovery.data.data.width != physicalTagWidth ||
        (parallelRestore != null &&
            (parallelRestore.data.dimensions.length != 1 ||
                parallelRestore.data.dimensions.single != logicalCount ||
                parallelRestore.data.elementWidth != physicalTagWidth))) {
      throw ArgumentError('Rename and recovery widths must match and represent '
          'every logical identity.');
    }
    if (initialMappings != null &&
        (initialMappings.length != logicalCount ||
            initialMappings.any((mapping) =>
                mapping < 0 || mapping >= (1 << physicalTagWidth)))) {
      throw ArgumentError.value(initialMappings, 'initialMappings',
          'Must contain one representable physical tag per logical identity.');
    }
    if (initialMappings == null && logicalCount > (1 << physicalTagWidth)) {
      throw ArgumentError(
          'The physical tag width cannot represent the default identity map.');
    }
    for (final update in updates) {
      update.requireProviderComposableWith(ReadyValidContract.readyAndValid,
          consumerName: name);
    }
    recovery.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    parallelRestore?.requireProviderComposableWith(
        ReadyValidContract.readyAndValid,
        consumerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localRecoveryActive = addInput('recoveryActive', recoveryActive);
    final localLookups = [
      for (var port = 0; port < lookupLogicalTags.length; port++)
        addInput('lookupLogicalTag$port', lookupLogicalTags[port],
            width: logicalTagWidth)
    ];
    this.updates = [
      for (var lane = 0; lane < updates.length; lane++)
        addPairInterface(updates[lane], PairRole.consumer,
            uniquify: (original) => 'update_${lane}_$original')
    ];
    this.recovery = addPairInterface(recovery, PairRole.consumer,
        uniquify: (original) => 'recovery_$original');
    this.parallelRestore = parallelRestore == null
        ? null
        : addPairInterface(parallelRestore, PairRole.consumer,
            uniquify: (original) => 'parallel_restore_$original');
    final localProposedUpdateEnables = proposedUpdateEnables == null
        ? null
        : [
            for (var lane = 0; lane < proposedUpdateEnables.length; lane++)
              addInput('proposedUpdateEnable$lane', proposedUpdateEnables[lane])
          ];
    mappings = [
      for (var logical = 0; logical < logicalCount; logical++)
        addOutput('mapping$logical', width: physicalTagWidth)
    ];
    mappingsAfterUpdatePrefixes = [
      for (var prefix = 0; prefix <= updates.length; prefix++)
        [
          for (var logical = 0; logical < logicalCount; logical++)
            addOutput('mappingAfterUpdatePrefix${prefix}_$logical',
                width: physicalTagWidth)
        ]
    ];
    mappingsAfterUpdates = mappingsAfterUpdatePrefixes.last;
    lookupPhysicalTags = [
      for (var port = 0; port < localLookups.length; port++)
        addOutput('lookupPhysicalTag$port', width: physicalTagWidth)
    ];
    stalePhysicalTags = [
      for (var lane = 0; lane < updates.length; lane++)
        addOutput('stalePhysicalTag$lane', width: physicalTagWidth)
    ];
    addOutput('invalidUpdates', width: updates.length);
    addOutput('invalidLookups', width: localLookups.length);
    addOutput('invalidRecovery');
    addOutput('conflictingRecovery');

    final capacityFillsLogicalSpace = logicalCount == (1 << logicalTagWidth);
    Logic inRange(Logic logicalTag, String operation) =>
        capacityFillsLogicalSpace
            ? Const(1)
            : logicalTag
                .lt(Const(logicalCount, width: logicalTagWidth))
                .named('${name}_${operation}_in_range');
    final updateInRange = [
      for (var lane = 0; lane < this.updates.length; lane++)
        inRange(this.updates[lane].data.logicalTag, 'update_$lane')
    ];
    final lookupInRange = [
      for (var port = 0; port < localLookups.length; port++)
        inRange(localLookups[port], 'lookup_$port')
    ];
    final recoveryInRange = inRange(this.recovery.data.index, 'recovery');
    for (final update in this.updates) {
      update.ready <= ~localRecoveryActive;
    }
    final parallelRestoreValid =
        this.parallelRestore?.valid ?? Const(0, width: 1);
    if (this.parallelRestore != null) {
      this.parallelRestore!.ready <= localRecoveryActive;
    }
    this.recovery.ready <= localRecoveryActive & ~parallelRestoreValid;
    final acceptedUpdates = [
      for (var lane = 0; lane < this.updates.length; lane++)
        (this.updates[lane].accepted & updateInRange[lane])
            .named('${name}_update_${lane}_accepted')
    ];
    final visibleUpdates = [
      for (final update in localProposedUpdateEnables ?? acceptedUpdates)
        (update & ~localRecoveryActive).named('${name}_visible_update')
    ];
    final acceptedRecovery = (this.recovery.accepted &
            this.recovery.data.writeEnable &
            recoveryInRange)
        .named('${name}_recovery_accepted');
    final acceptedParallelRestore =
        (this.parallelRestore?.accepted ?? Const(0, width: 1))
            .named('${name}_parallel_restore_accepted');
    final parallelMappings = this.parallelRestore?.data.arrayElements;

    for (var logical = 0; logical < logicalCount; logical++) {
      var updated = mappings[logical];
      for (var prefix = 0; prefix <= this.updates.length; prefix++) {
        final recoveryMatches =
            (acceptedRecovery & this.recovery.data.index.eq(logical))
                .named('${name}_recovery_matches_${logical}_at_$prefix');
        mappingsAfterUpdatePrefixes[prefix][logical] <=
            mux(
                acceptedParallelRestore,
                parallelMappings?[logical] ?? mappings[logical],
                mux(recoveryMatches, this.recovery.data.data, updated));
        if (prefix < this.updates.length) {
          final laneMatches = (visibleUpdates[prefix] &
                  this.updates[prefix].data.logicalTag.eq(logical))
              .named('${name}_update_${prefix}_matches_mapping_$logical');
          updated = mux(
            laneMatches,
            this.updates[prefix].data.physicalTag,
            updated,
          ).named('${name}_mapping_${logical}_after_update_$prefix');
        }
      }
    }

    Logic selectMapping(
        List<Logic> candidateMappings, Logic logicalTag, String operation) {
      var selected = candidateMappings.last;
      for (var logical = logicalCount - 2; logical >= 0; logical--) {
        selected =
            mux(logicalTag.eq(logical), candidateMappings[logical], selected)
                .named('${name}_${operation}_mapping_$logical');
      }
      return selected;
    }

    for (var lane = 0; lane < this.updates.length; lane++) {
      var stale = selectMapping(
          mappings, this.updates[lane].data.logicalTag, 'stale_$lane');
      for (var earlier = 0; earlier < lane; earlier++) {
        final earlierMatches = (visibleUpdates[earlier] &
                this
                    .updates[earlier]
                    .data
                    .logicalTag
                    .eq(this.updates[lane].data.logicalTag))
            .named('${name}_${earlier}_bypasses_stale_$lane');
        stale =
            mux(earlierMatches, this.updates[earlier].data.physicalTag, stale)
                .named('${name}_stale_${lane}_after_$earlier');
      }
      stalePhysicalTags[lane] <= stale;
    }
    for (var port = 0; port < localLookups.length; port++) {
      var selected =
          selectMapping(mappings, localLookups[port], 'lookup_$port');
      for (var lane = 0; lane < this.lookupUpdateCounts[port]; lane++) {
        final updateMatches = (visibleUpdates[lane] &
                this.updates[lane].data.logicalTag.eq(localLookups[port]))
            .named('${name}_update_${lane}_bypasses_lookup_$port');
        selected =
            mux(updateMatches, this.updates[lane].data.physicalTag, selected)
                .named('${name}_lookup_${port}_after_$lane');
      }
      final recoveryMatches =
          (acceptedRecovery & this.recovery.data.index.eq(localLookups[port]))
              .named('${name}_recovery_bypasses_lookup_$port');
      selected = mux(recoveryMatches, this.recovery.data.data, selected);
      if (parallelMappings != null) {
        final restored = selectMapping(
            parallelMappings, localLookups[port], 'restored_lookup_$port');
        selected = mux(acceptedParallelRestore, restored, selected);
      }
      lookupPhysicalTags[port] <= selected;
    }
    invalidUpdates <=
        [
          for (var lane = this.updates.length - 1; lane >= 0; lane--)
            this.updates[lane].accepted & ~updateInRange[lane]
        ].concat();
    invalidLookups <=
        [
          for (var port = localLookups.length - 1; port >= 0; port--)
            ~lookupInRange[port]
        ].concat();
    invalidRecovery <=
        this.recovery.accepted &
            this.recovery.data.writeEnable &
            ~recoveryInRange;
    conflictingRecovery <=
        localRecoveryActive & parallelRestoreValid & this.recovery.valid;

    final initial =
        initialMappings ?? List.generate(logicalCount, (logical) => logical);
    List<Conditional> updatesFor(List<Logic> target) => [
          for (var logical = 0; logical < logicalCount; logical++) ...[
            for (var lane = 0; lane < this.updates.length; lane++)
              If(
                  acceptedUpdates[lane] &
                      this.updates[lane].data.logicalTag.eq(logical),
                  then: [
                    target[logical] < this.updates[lane].data.physicalTag,
                  ]),
            If(acceptedRecovery & this.recovery.data.index.eq(logical), then: [
              target[logical] < this.recovery.data.data,
            ]),
            If(acceptedParallelRestore, then: [
              target[logical] <
                  (parallelMappings?[logical] ?? mappings[logical]),
            ]),
          ],
        ];
    if (storageImplementation == null) {
      Sequential(
          localClk,
          reset: localReset,
          resetValues: {
            for (var logical = 0; logical < logicalCount; logical++)
              mappings[logical]: initial[logical],
          },
          updatesFor(mappings));
    } else {
      final next = [
        for (var logical = 0; logical < logicalCount; logical++)
          Logic(name: '${name}_next_$logical', width: physicalTagWidth)
      ];
      Combinational([
        for (var logical = 0; logical < logicalCount; logical++)
          next[logical] < mappings[logical],
        ...updatesFor(next),
      ]);
      connectRegisterFileBank(
        clk: localClk,
        reset: localReset,
        current: mappings,
        next: next,
        resetValues: [
          for (final value in initial) LogicValue.ofInt(value, physicalTagWidth)
        ],
        implementation: storageImplementation,
        name: '${name}_storage',
      );
    }
  }
}
