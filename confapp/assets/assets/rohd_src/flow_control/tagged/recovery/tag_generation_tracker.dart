// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tag_generation_tracker.dart
// Opt-in generation tracking for early tag reuse.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Tracks reuse generations for a bounded tag space.
///
/// Each accepted release advances that tag's wrapping generation.
/// [allocationGeneration] includes an accepted same-cycle release of the
/// lookup tag, allowing an allocator that exposes same-cycle reuse to stamp
/// the new owner correctly. [observedCurrent] checks a returned generational
/// identity against the currently owned generation.
///
/// This scalar adapter uses [MultiTagGenerationTracker] for generation state.
/// Out-of-range lookups return zero and out-of-range releases are consumed
/// without advancing any generation.
/// {@category Flow Control}
class TagGenerationTracker extends Module
    implements StateTransactionCapabilityProvider {
  /// Number of independently generated tags.
  final int capacity;

  /// Width of each wrapping generation counter.
  final int generationWidth;

  @override
  StateTransactionCapabilities get stateTransactionCapabilities =>
      StateTransactionCapabilities.unsupported;

  /// Stream advancing the generation of released tags.
  late final ReadyValidInterface<TagRelease> release;

  /// Current stored generation for the lookup tag.
  Logic get currentGeneration => output('currentGeneration');

  /// Generation to stamp on a new allocation of the lookup tag.
  Logic get allocationGeneration => output('allocationGeneration');

  /// High when the observed identity carries the current generation.
  Logic get observedCurrent => output('observedCurrent');

  /// High when the identity remains current after a same-cycle release.
  Logic get observedCurrentAfterRelease =>
      output('observedCurrentAfterRelease');

  /// High when the lookup tag is outside the configured domain.
  Logic get invalidLookupTag => output('invalidLookupTag');

  /// High when the observed identity tag is outside the configured domain.
  Logic get invalidObservedTag => output('invalidObservedTag');

  /// High when an accepted release tag is outside the configured domain.
  Logic get invalidReleaseTag => output('invalidReleaseTag');

  /// Creates a bounded wrapping-generation tracker.
  TagGenerationTracker({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<TagRelease> release,
    required Logic lookupTag,
    required GenerationalTag observedIdentity,
    required this.capacity,
    required this.generationWidth,
    super.name = 'tag_generation_tracker',
  }) : super(
          definitionName:
              'TagGenerationTracker_C${capacity}_G${generationWidth}_'
              'T${lookupTag.width}',
        ) {
    if (capacity < 1) {
      throw ArgumentError.value(capacity, 'capacity', 'Must be positive.');
    }
    if (generationWidth < 1) {
      throw ArgumentError.value(
          generationWidth, 'generationWidth', 'Must be positive.');
    }
    final minimumTagWidth = max(1, capacity.log2Ceil);
    if (release.data.tag.width < minimumTagWidth ||
        lookupTag.width != release.data.tag.width ||
        observedIdentity.tag.width != release.data.tag.width ||
        observedIdentity.generation.width != generationWidth) {
      throw ArgumentError('Tag widths must match and represent every entry; '
          'the observed generation must be $generationWidth bits.');
    }
    release.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localLookupTag =
        addInput('lookupTag', lookupTag, width: lookupTag.width);
    final localObservedIdentity =
        addTypedInput('observedIdentity', observedIdentity);
    this.release = addPairInterface(release, PairRole.consumer,
        uniquify: (original) => 'release_$original');
    addOutput('currentGeneration', width: generationWidth);
    addOutput('allocationGeneration', width: generationWidth);
    addOutput('observedCurrent');
    addOutput('observedCurrentAfterRelease');
    addOutput('invalidLookupTag');
    addOutput('invalidObservedTag');
    addOutput('invalidReleaseTag');
    final capacityFillsTagSpace = capacity == (1 << release.data.tag.width);
    final releaseInRange = capacityFillsTagSpace
        ? Const(1)
        : this
            .release
            .data
            .tag
            .lt(Const(capacity, width: this.release.data.tag.width));
    final releaseMask = ReadyAndValidInterface(
        Logic(name: '${name}_release_mask', width: capacity));
    releaseMask.valid <= this.release.valid;
    releaseMask.data <=
        [
          for (var index = 0; index < capacity; index++)
            this.release.data.tag.eq(index)
        ].rconcat();
    this.release.ready <= releaseMask.ready;
    final tracker = MultiTagGenerationTracker(
        clk: localClk,
        reset: localReset,
        releaseMask: releaseMask,
        allocationTags: [localLookupTag],
        observedIdentities: [localObservedIdentity],
        capacity: capacity,
        generationWidth: generationWidth,
        name: '${name}_generations');

    Logic selectedGeneration = Const(0, width: generationWidth);
    for (var index = capacity - 1; index >= 0; index--) {
      selectedGeneration = mux(localLookupTag.eq(index),
          tracker.currentGenerations[index], selectedGeneration);
    }
    currentGeneration <= selectedGeneration;
    allocationGeneration <=
        mux(tracker.invalidAllocationTags[0], Const(0, width: generationWidth),
            tracker.allocationGenerations.single);
    observedCurrent <= tracker.observedCurrent[0];
    observedCurrentAfterRelease <= tracker.observedCurrentAfterRelease[0];
    invalidLookupTag <= tracker.invalidAllocationTags[0];
    invalidObservedTag <= tracker.invalidObservedTags[0];
    invalidReleaseTag <= this.release.accepted & ~releaseInRange;
  }
}
