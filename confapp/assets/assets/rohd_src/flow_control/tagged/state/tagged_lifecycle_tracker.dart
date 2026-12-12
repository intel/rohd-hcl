// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_lifecycle_tracker.dart
// Direct-index tagged lifecycle and arbitrary ownership metadata.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Tracks live, canceled, and released tags with arbitrary owner metadata.
///
/// Cancellation quarantines an entry but does not release it. A separately
/// accepted [release] is required before the tag becomes free. If operations
/// target one tag in the same cycle, allocation wins over release and
/// cancellation wins over allocation. This permits atomic replacement and
/// immediate cancellation without making a canceled tag reusable.
///
/// Tag cancellation can see a same-cycle allocation; [cancellationMask] only
/// targets registered live entries. Owner payload storage is shared with
/// [ReadyValidMultiMetadataTable], using its registered lookup view.
/// {@category Flow Control}
class TaggedLifecycleTracker<LogicType extends Logic> extends Module {
  /// Number of directly indexed lifecycle entries.
  final int capacity;

  /// Width required to represent every entry.
  final int tagWidth;

  /// Stream allocating a tag and recording its owner metadata.
  late final ReadyValidInterface<Tagged<LogicType>> allocation;

  /// Stream quarantining a live tag.
  late final ReadyValidInterface<TagCancel> cancel;

  /// Optional stream quarantining a mask of live tags atomically.
  late final ReadyValidInterface<Logic>? cancellationMask;

  /// Stream ending ownership and making a live tag reusable.
  late final ReadyValidInterface<TagRelease> release;

  /// Owner metadata for every directly indexed entry.
  late final List<LogicType> entryData;

  /// One live-state bit per directly indexed entry.
  Logic get liveTags => output('liveTags');

  /// One cancellation-state bit per directly indexed entry.
  Logic get canceledTags => output('canceledTags');

  /// Metadata selected by the lookup tag.
  late final LogicType lookupData;

  /// High when the lookup tag selects a live entry.
  Logic get lookupLive => output('lookupLive');

  /// High when the selected live entry has been canceled.
  Logic get lookupCanceled => output('lookupCanceled');

  /// Number of live entries, including quarantined entries.
  Logic get liveCount => output('liveCount');

  /// High when no entry is live.
  Logic get empty => output('empty');

  /// High when every entry is live.
  Logic get full => output('full');

  /// High when an accepted allocation has an out-of-range tag.
  Logic get invalidAllocation => output('invalidAllocation');

  /// High when an allocation replaces a live tag without releasing it.
  Logic get duplicateAllocation => output('duplicateAllocation');

  /// High when an accepted cancellation has an out-of-range tag.
  Logic get invalidCancel => output('invalidCancel');

  /// High when an accepted cancellation does not identify a live tag.
  Logic get cancelUnallocated => output('cancelUnallocated');

  /// High when an accepted cancellation selects an already canceled tag.
  Logic get duplicateCancel => output('duplicateCancel');

  /// High when an accepted release has an out-of-range tag.
  Logic get invalidRelease => output('invalidRelease');

  /// High when an accepted release does not identify a live tag.
  Logic get doubleRelease => output('doubleRelease');

  /// High when the lookup tag is outside the configured domain.
  Logic get invalidLookup => output('invalidLookup');

  /// Creates a direct-index tagged lifecycle tracker.
  TaggedLifecycleTracker({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Tagged<LogicType>> allocation,
    required ReadyValidInterface<TagCancel> cancel,
    required ReadyValidInterface<TagRelease> release,
    required Logic lookupTag,
    required this.capacity,
    ReadyValidInterface<Logic>? cancellationMask,
    super.name = 'tagged_lifecycle_tracker',
  })  : tagWidth = allocation.data.tag.width,
        super(
          definitionName: 'TaggedLifecycleTracker_'
              'C${capacity}_W${allocation.data.data.width}_'
              'RW${cancel.data.reasonWidth}_'
              '${cancellationMask == null ? 'NoMask' : 'Mask'}_'
              '${payloadShapeIdentity(allocation.data)}',
        ) {
    if (capacity < 1) {
      throw ArgumentError.value(capacity, 'capacity', 'Must be positive.');
    }
    final minimumTagWidth = max(1, capacity.log2Ceil);
    if (tagWidth < minimumTagWidth ||
        cancel.data.tag.width != tagWidth ||
        release.data.tag.width != tagWidth ||
        lookupTag.width != tagWidth) {
      throw ArgumentError('All lifecycle tags must have matching widths of at '
          'least $minimumTagWidth bits.');
    }
    if (cancellationMask != null && cancellationMask.data.width != capacity) {
      throw ArgumentError.value(cancellationMask, 'cancellationMask',
          'Must contain one bit per lifecycle entry.');
    }
    allocation.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    cancel.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    cancellationMask?.requireProviderComposableWith(
        ReadyValidContract.readyAndValid,
        consumerName: '$name cancellation mask');
    release.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localLookupTag =
        addInput('lookupTag', lookupTag, width: lookupTag.width);
    this.allocation = addPairInterface(allocation, PairRole.consumer,
        uniquify: (original) => 'allocation_$original');
    this.cancel = addPairInterface(cancel, PairRole.consumer,
        uniquify: (original) => 'cancel_$original');
    this.cancellationMask = cancellationMask == null
        ? null
        : addPairInterface(
            cancellationMask,
            PairRole.consumer,
            uniquify: (original) => 'cancellation_mask_$original',
          );
    this.release = addPairInterface(release, PairRole.consumer,
        uniquify: (original) => 'release_$original');
    lookupData =
        addTypedPayloadOutput(this, 'lookupData', this.allocation.data.data);
    entryData = List.generate(
        capacity,
        (index) => addTypedPayloadOutput(
            this, 'entryData$index', this.allocation.data.data));
    addOutput('liveTags', width: capacity);
    addOutput('canceledTags', width: capacity);
    addOutput('lookupLive');
    addOutput('lookupCanceled');
    final countWidth = max(1, (capacity + 1).log2Ceil);
    addOutput('liveCount', width: countWidth);
    addOutput('empty');
    addOutput('full');
    addOutput('invalidAllocation');
    addOutput('duplicateAllocation');
    addOutput('invalidCancel');
    addOutput('cancelUnallocated');
    addOutput('duplicateCancel');
    addOutput('invalidRelease');
    addOutput('doubleRelease');
    addOutput('invalidLookup');

    this.cancel.ready <= Const(1);
    if (this.cancellationMask != null) {
      this.cancellationMask!.ready <= Const(1);
    }
    this.release.ready <= Const(1);

    final allocationAccepted =
        this.allocation.accepted.named('${name}_allocation_accepted');
    final cancelAccepted =
        this.cancel.accepted.named('${name}_cancel_accepted');
    final cancellationMaskAccepted =
        (this.cancellationMask?.accepted ?? Const(0))
            .named('${name}_cancellation_mask_accepted');
    final cancellationMaskValue =
        this.cancellationMask?.data ?? Const(0, width: capacity);
    final releaseAccepted =
        this.release.accepted.named('${name}_release_accepted');
    final capacityFillsTagSpace = capacity == (1 << tagWidth);
    Logic inRange(Logic tag, String operation) => capacityFillsTagSpace
        ? Const(1)
        : tag
            .lt(Const(capacity, width: tagWidth))
            .named('${name}_${operation}_in_range');
    final allocationInRange = inRange(this.allocation.data.tag, 'allocation');
    final cancelInRange = inRange(this.cancel.data.tag, 'cancel');
    final releaseInRange = inRange(this.release.data.tag, 'release');
    final lookupInRange = inRange(localLookupTag, 'lookup');
    final live =
        List.generate(capacity, (index) => Logic(name: '${name}_live_$index'));
    final canceled = List.generate(
        capacity, (index) => Logic(name: '${name}_canceled_$index'));
    final metadata = ReadyValidMultiMetadataTable(
      clk: localClk,
      reset: localReset,
      writes: [this.allocation],
      lookupTags: [localLookupTag],
      capacity: capacity,
      name: '${name}_metadata',
    );

    Logic allocationWasLive = Const(0);
    Logic cancelWasLive = Const(0);
    Logic cancelWasCanceled = Const(0);
    Logic releaseWasLive = Const(0);
    Logic selectedLive = Const(0);
    Logic selectedCanceled = Const(0);
    for (var index = capacity - 1; index >= 0; index--) {
      allocationWasLive = mux(
          this.allocation.data.tag.eq(index), live[index], allocationWasLive);
      cancelWasLive =
          mux(this.cancel.data.tag.eq(index), live[index], cancelWasLive);
      cancelWasCanceled = mux(
          this.cancel.data.tag.eq(index), canceled[index], cancelWasCanceled);
      releaseWasLive =
          mux(this.release.data.tag.eq(index), live[index], releaseWasLive);
      selectedLive = mux(localLookupTag.eq(index), live[index], selectedLive);
      selectedCanceled =
          mux(localLookupTag.eq(index), canceled[index], selectedCanceled);
    }

    final validAllocation = (allocationAccepted & allocationInRange)
        .named('${name}_valid_allocation');
    final validCancel =
        (cancelAccepted & cancelInRange).named('${name}_valid_cancel');
    final validRelease =
        (releaseAccepted & releaseInRange).named('${name}_valid_release');
    final allocationReleasesSameTag =
        (validRelease & this.release.data.tag.eq(this.allocation.data.tag))
            .named('${name}_allocation_releases_same_tag');
    final cancelAllocatesSameTag =
        (validAllocation & this.allocation.data.tag.eq(this.cancel.data.tag))
            .named('${name}_cancel_allocates_same_tag');

    invalidAllocation <= allocationAccepted & ~allocationInRange;
    duplicateAllocation <=
        validAllocation & allocationWasLive & ~allocationReleasesSameTag;
    invalidCancel <= cancelAccepted & ~cancelInRange;
    final maskTargetsUnallocated = (cancellationMaskAccepted &
            (cancellationMaskValue & ~live.rconcat()).or())
        .named('${name}_mask_targets_unallocated');
    final maskTargetsCanceled = (cancellationMaskAccepted &
            (cancellationMaskValue & canceled.rconcat()).or())
        .named('${name}_mask_targets_canceled');
    cancelUnallocated <=
        (validCancel & ~(cancelWasLive | cancelAllocatesSameTag)) |
            maskTargetsUnallocated;
    duplicateCancel <=
        (validCancel & cancelWasCanceled & ~cancelAllocatesSameTag) |
            maskTargetsCanceled;
    invalidRelease <= releaseAccepted & ~releaseInRange;
    doubleRelease <= validRelease & ~releaseWasLive;
    invalidLookup <= ~lookupInRange;
    lookupLive <= lookupInRange & selectedLive;
    lookupCanceled <= lookupInRange & selectedLive & selectedCanceled;
    lookupData <= metadata.registeredLookupData.single;
    liveTags <= live.rconcat();
    canceledTags <= canceled.rconcat();
    for (var index = 0; index < capacity; index++) {
      entryData[index] <= metadata.registeredEntryData[index];
    }

    final allocationEntries = List.generate(
        capacity,
        (index) => (validAllocation & this.allocation.data.tag.eq(index))
            .named('${name}_allocate_$index'));
    final cancelEntries = List.generate(
        capacity,
        (index) => ((validCancel &
                    this.cancel.data.tag.eq(index) &
                    (live[index] | allocationEntries[index])) |
                (cancellationMaskAccepted &
                    cancellationMaskValue[index] &
                    live[index]))
            .named('${name}_cancel_$index'));
    final releaseEntries = List.generate(
        capacity,
        (index) =>
            (validRelease & this.release.data.tag.eq(index) & live[index])
                .named('${name}_release_$index'));

    final liveSum = live
        .map((entry) => entry.zeroExtend(countWidth))
        .reduce((left, right) => left + right)
        .named('${name}_live_sum');
    liveCount <= liveSum;
    empty <= liveSum.eq(0);
    full <= liveSum.eq(capacity);

    Sequential(localClk, reset: localReset, resetValues: {
      for (final entry in live) entry: 0,
      for (final entry in canceled) entry: 0,
    }, [
      for (var index = 0; index < capacity; index++) ...[
        live[index] <
            (live[index] & ~releaseEntries[index]) | allocationEntries[index],
        canceled[index] <
            ((canceled[index] &
                        ~releaseEntries[index] &
                        ~allocationEntries[index]) |
                    cancelEntries[index])
                .named('${name}_next_canceled_$index'),
      ],
    ]);
  }
}
