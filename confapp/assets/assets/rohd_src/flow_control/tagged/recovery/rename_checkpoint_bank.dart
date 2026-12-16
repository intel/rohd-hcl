// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// rename_checkpoint_bank.dart
// Full-snapshot checkpoint storage for rename mappings.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/memory/storage/register_file_bank.dart';

/// Stores full snapshots of a rename map.
///
/// Accepted [captures] copy each lane's corresponding mapping snapshot into
/// the selected checkpoint. Capture lanes are ordered, so a later lane wins a
/// same-tag collision. Accepted [release] transactions invalidate a checkpoint.
/// Reading is combinational so [selectedMappings] can directly feed a
/// [ReadyValidRecoverySequencer].
///
/// Checkpoint identity allocation is intentionally separate; compose this bank
/// with an [IndexAllocator] so allocation policy and snapshot storage remain
/// independently replaceable.
/// {@category Flow Control}
class RenameCheckpointBank extends Module
    implements StateTransactionCapabilityProvider {
  /// Number of simultaneously retained checkpoints.
  final int checkpointCount;

  /// Number of mappings in each snapshot.
  final int logicalCount;

  /// Width of checkpoint identities.
  final int checkpointTagWidth;

  @override
  StateTransactionCapabilities get stateTransactionCapabilities =>
      StateTransactionCapabilities.unsupported;

  /// Stream capturing the current map under a checkpoint identity.
  late final ReadyValidInterface<Logic> capture;

  /// Ordered checkpoint-capture lanes.
  ///
  /// Lane zero is also exposed as [capture] for compatibility.
  late final List<ReadyValidInterface<Logic>> captures;

  /// Stream releasing checkpoint storage.
  late final ReadyValidInterface<TagRelease> release;

  /// Stream invalidating checkpoints selected by its payload mask.
  ///
  /// When omitted at construction, this stream is tied inactive internally.
  late final ReadyValidInterface<Logic> invalidate;

  /// Streams clearing selected entries from every retained snapshot.
  ///
  /// This supports bit-vector snapshots whose older resources may be released
  /// after capture. When omitted, no snapshot entries are modified globally.
  late final List<ReadyValidInterface<TagRelease>> clearEntries;

  /// Mapping snapshot selected by the read checkpoint identity.
  late final List<Logic> selectedMappings;

  /// High when the selected checkpoint contains a snapshot.
  Logic get selectedValid => output('selectedValid');

  /// High when an accepted capture has an invalid checkpoint identity.
  Logic get invalidCapture => output('invalidCapture');

  /// High when an accepted capture replaces a live checkpoint.
  Logic get overwrite => output('overwrite');

  /// High when an accepted release has an invalid checkpoint identity.
  Logic get invalidRelease => output('invalidRelease');

  /// High when an accepted release selects no live checkpoint.
  Logic get doubleRelease => output('doubleRelease');

  /// Creates a full-snapshot rename checkpoint bank.
  RenameCheckpointBank({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Logic> capture,
    required ReadyValidInterface<TagRelease> release,
    required List<Logic> liveMappings,
    required Logic selectedCheckpoint,
    required this.checkpointCount,
    ReadyValidInterface<Logic>? invalidate,
    List<ReadyValidInterface<TagRelease>> clearEntries = const [],
    List<ReadyValidInterface<Logic>> additionalCaptures = const [],
    List<List<Logic>> additionalLiveMappings = const [],
    RegisterFileFunctor? storageImplementation,
    super.name = 'rename_checkpoint_bank',
  })  : logicalCount = liveMappings.length,
        checkpointTagWidth = max(1, checkpointCount.log2Ceil),
        super(
          definitionName: 'RenameCheckpointBank_'
              'C${checkpointCount}_L${liveMappings.length}_'
              'W${liveMappings.first.width}_N${additionalCaptures.length + 1}'
              '${storageImplementation == null ? '' : '_'}'
              '${storageImplementation?.identity ?? ''}',
        ) {
    if (checkpointCount < 1 || liveMappings.isEmpty) {
      throw ArgumentError('Checkpoint and logical counts must be positive.');
    }
    final captureInputs = [capture, ...additionalCaptures];
    final captureMappings = [liveMappings, ...additionalLiveMappings];
    if (additionalCaptures.length != additionalLiveMappings.length ||
        captureInputs.any(
            (captureLane) => captureLane.data.width != checkpointTagWidth) ||
        release.data.tag.width != checkpointTagWidth ||
        (invalidate != null && invalidate.data.width != checkpointCount) ||
        clearEntries.any((clear) =>
            clear.data.tag.width != max(1, liveMappings.length.log2Ceil)) ||
        selectedCheckpoint.width != checkpointTagWidth ||
        captureMappings.any((mappings) =>
            mappings.length != logicalCount ||
            mappings
                .any((mapping) => mapping.width != liveMappings.first.width))) {
      throw ArgumentError(
          'Checkpoint identities and mapping widths must be consistent.');
    }
    for (final captureLane in captureInputs) {
      captureLane.requireProviderComposableWith(
          ReadyValidContract.readyAndValid,
          consumerName: name);
    }
    release.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    invalidate?.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    for (final clear in clearEntries) {
      clear.requireProviderComposableWith(ReadyValidContract.readyAndValid,
          consumerName: name);
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localMappings = [
      for (var lane = 0; lane < captureMappings.length; lane++)
        [
          for (var logical = 0; logical < logicalCount; logical++)
            addInput(
                'liveMapping${lane}_$logical', captureMappings[lane][logical],
                width: captureMappings[lane][logical].width)
        ]
    ];
    final localSelectedCheckpoint = addInput(
        'selectedCheckpoint', selectedCheckpoint,
        width: checkpointTagWidth);
    captures = [
      for (var lane = 0; lane < captureInputs.length; lane++)
        addPairInterface(captureInputs[lane], PairRole.consumer,
            uniquify: (original) => 'capture_${lane}_$original')
    ];
    this.capture = captures.first;
    this.release = addPairInterface(release, PairRole.consumer,
        uniquify: (original) => 'release_$original');
    if (invalidate == null) {
      this.invalidate = ReadyAndValidInterface(
          Logic(name: '${name}_unused_invalidate', width: checkpointCount));
      this.invalidate.valid <= Const(0);
      this.invalidate.data <= Const(0, width: checkpointCount);
    } else {
      this.invalidate = addPairInterface(invalidate, PairRole.consumer,
          uniquify: (original) => 'invalidate_$original');
    }
    this.clearEntries = [
      for (var lane = 0; lane < clearEntries.length; lane++)
        addPairInterface(clearEntries[lane], PairRole.consumer,
            uniquify: (original) => 'clear_${lane}_$original')
    ];
    selectedMappings = [
      for (var logical = 0; logical < logicalCount; logical++)
        addOutput('selectedMapping$logical', width: liveMappings.first.width)
    ];
    addOutput('selectedValid');
    addOutput('invalidCapture');
    addOutput('overwrite');
    addOutput('invalidRelease');
    addOutput('doubleRelease');

    for (final captureLane in captures) {
      captureLane.ready <= Const(1);
    }
    this.release.ready <= Const(1);
    this.invalidate.ready <= Const(1);
    for (final clear in this.clearEntries) {
      clear.ready <= Const(1);
    }
    final checkpointSpaceIsFull = checkpointCount == (1 << checkpointTagWidth);
    Logic inRange(Logic tag, String operation) => checkpointSpaceIsFull
        ? Const(1)
        : tag
            .lt(Const(checkpointCount, width: checkpointTagWidth))
            .named('${name}_${operation}_in_range');
    final captureInRange = [
      for (var lane = 0; lane < captures.length; lane++)
        inRange(captures[lane].data, 'capture_$lane')
    ];
    final releaseInRange = inRange(this.release.data.tag, 'release');
    final selectedInRange = inRange(localSelectedCheckpoint, 'selected');
    final valid = [
      for (var checkpoint = 0; checkpoint < checkpointCount; checkpoint++)
        Logic(name: '${name}_valid_$checkpoint')
    ];
    final snapshots = [
      for (var checkpoint = 0; checkpoint < checkpointCount; checkpoint++)
        [
          for (var logical = 0; logical < logicalCount; logical++)
            Logic(
                name: '${name}_${checkpoint}_mapping_$logical',
                width: liveMappings.first.width)
        ]
    ];

    var releaseWasValid = valid.last;
    var selectedIsValid = valid.last;
    for (var checkpoint = checkpointCount - 2; checkpoint >= 0; checkpoint--) {
      releaseWasValid = mux(this.release.data.tag.eq(checkpoint),
          valid[checkpoint], releaseWasValid);
      selectedIsValid = mux(localSelectedCheckpoint.eq(checkpoint),
          valid[checkpoint], selectedIsValid);
    }
    final acceptedCaptures = [
      for (var lane = 0; lane < captures.length; lane++)
        (captures[lane].accepted & captureInRange[lane])
            .named('${name}_capture_$lane')
    ];
    final invalidCaptures = [
      for (var lane = 0; lane < captures.length; lane++)
        captures[lane].accepted & ~captureInRange[lane]
    ];
    invalidCapture <= invalidCaptures.reduce((left, right) => left | right);
    final overwriteLanes = <Logic>[];
    for (var lane = 0; lane < captures.length; lane++) {
      Logic wasValid = Const(0);
      for (var checkpoint = checkpointCount - 1;
          checkpoint >= 0;
          checkpoint--) {
        var validBeforeCapture = valid[checkpoint] &
            ~(this.release.accepted &
                releaseInRange &
                this.release.data.tag.eq(checkpoint)) &
            ~(this.invalidate.accepted & this.invalidate.data[checkpoint]);
        for (var earlier = 0; earlier < lane; earlier++) {
          validBeforeCapture = validBeforeCapture |
              (acceptedCaptures[earlier] &
                  captures[earlier].data.eq(checkpoint));
        }
        wasValid = mux(
            captures[lane].data.eq(checkpoint), validBeforeCapture, wasValid);
      }
      overwriteLanes.add(acceptedCaptures[lane] & wasValid);
    }
    overwrite <= overwriteLanes.reduce((left, right) => left | right);
    invalidRelease <= this.release.accepted & ~releaseInRange;
    doubleRelease <= this.release.accepted & releaseInRange & ~releaseWasValid;
    selectedValid <= selectedInRange & selectedIsValid;
    for (var logical = 0; logical < logicalCount; logical++) {
      var selected = snapshots.last[logical];
      for (var checkpoint = checkpointCount - 2;
          checkpoint >= 0;
          checkpoint--) {
        selected = mux(localSelectedCheckpoint.eq(checkpoint),
                snapshots[checkpoint][logical], selected)
            .named('${name}_selected_${logical}_from_$checkpoint');
      }
      selectedMappings[logical] <= selected;
    }

    final acceptedRelease =
        (this.release.accepted & releaseInRange & releaseWasValid)
            .named('${name}_release');
    final acceptedInvalidation =
        this.invalidate.accepted.named('${name}_invalidate');
    Logic clearTagInRange(ReadyValidInterface<TagRelease> clear, int lane) {
      if (logicalCount == (1 << clear.data.tag.width)) {
        return Const(1);
      }
      return clear.data.tag
          .lt(Const(logicalCount, width: clear.data.tag.width))
          .named('${name}_clear_${lane}_in_range');
    }

    final clearInRange = [
      for (var lane = 0; lane < this.clearEntries.length; lane++)
        clearTagInRange(this.clearEntries[lane], lane)
    ];
    Sequential(localClk, reset: localReset, resetValues: {
      for (final entry in valid) entry: 0,
      if (storageImplementation == null)
        for (final snapshot in snapshots)
          for (final mapping in snapshot) mapping: 0,
    }, [
      for (var checkpoint = 0; checkpoint < checkpointCount; checkpoint++) ...[
        If(acceptedRelease & this.release.data.tag.eq(checkpoint), then: [
          valid[checkpoint] < 0,
        ]),
        If(acceptedInvalidation & this.invalidate.data[checkpoint], then: [
          valid[checkpoint] < 0,
        ]),
        if (storageImplementation == null)
          for (var logical = 0; logical < logicalCount; logical++)
            for (var lane = 0; lane < this.clearEntries.length; lane++)
              If(
                  this.clearEntries[lane].accepted &
                      clearInRange[lane] &
                      this.clearEntries[lane].data.tag.eq(logical),
                  then: [
                    snapshots[checkpoint][logical] < 0,
                  ]),
        for (var lane = 0; lane < captures.length; lane++)
          If(acceptedCaptures[lane] & captures[lane].data.eq(checkpoint),
              then: [
                valid[checkpoint] < 1,
                if (storageImplementation == null)
                  for (var logical = 0; logical < logicalCount; logical++)
                    snapshots[checkpoint][logical] <
                        localMappings[lane][logical],
              ]),
      ],
    ]);
    if (storageImplementation != null) {
      final width = liveMappings.first.width;
      final packedCurrent = [
        for (var checkpoint = 0; checkpoint < checkpointCount; checkpoint++)
          Logic(
              name: '${name}_snapshot_$checkpoint', width: logicalCount * width)
      ];
      final packedNext = <Logic>[];
      for (var checkpoint = 0; checkpoint < checkpointCount; checkpoint++) {
        final next = [
          for (var logical = 0; logical < logicalCount; logical++)
            Logic(name: '${name}_next_${checkpoint}_$logical', width: width)
        ];
        for (var logical = 0; logical < logicalCount; logical++) {
          snapshots[checkpoint][logical] <=
              packedCurrent[checkpoint]
                  .getRange(logical * width, (logical + 1) * width);
        }
        Combinational([
          for (var logical = 0; logical < logicalCount; logical++)
            next[logical] < snapshots[checkpoint][logical],
          for (var logical = 0; logical < logicalCount; logical++)
            for (var lane = 0; lane < this.clearEntries.length; lane++)
              If(
                  this.clearEntries[lane].accepted &
                      clearInRange[lane] &
                      this.clearEntries[lane].data.tag.eq(logical),
                  then: [next[logical] < 0]),
          for (var lane = 0; lane < captures.length; lane++)
            If(acceptedCaptures[lane] & captures[lane].data.eq(checkpoint),
                then: [
                  for (var logical = 0; logical < logicalCount; logical++)
                    next[logical] < localMappings[lane][logical],
                ]),
        ]);
        packedNext.add(next.rconcat());
      }
      connectRegisterFileBank(
        clk: localClk,
        reset: localReset,
        current: packedCurrent,
        next: packedNext,
        resetValues: List.filled(checkpointCount,
            LogicValue.filled(logicalCount * width, LogicValue.zero)),
        implementation: storageImplementation,
        name: '${name}_storage',
      );
    }
  }
}
