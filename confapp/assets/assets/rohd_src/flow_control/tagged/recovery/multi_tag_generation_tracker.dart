// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_tag_generation_tracker.dart
// Parallel generation stamping and stale-identity validation.
//
// 2026 August 31
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/memory/storage/register_file_bank.dart';

/// Tracks reuse generations with parallel allocation and observation ports.
///
/// An accepted [releaseMask] advances every selected tag once. Allocation
/// generations include accepted same-cycle releases. [observedCurrent]
/// validates pre-release state, so it can safely decide whether a completion
/// may be accepted when that acceptance itself causes release.
/// {@category Flow Control}
class MultiTagGenerationTracker extends Module
    implements StateTransactionCapabilityProvider {
  /// Number of independently generated tags.
  final int capacity;

  /// Width of each wrapping generation counter.
  final int generationWidth;

  /// Number of tags requesting allocation generations.
  final int allocationPortCount;

  /// Number of returned identities being validated.
  final int observationPortCount;

  @override
  StateTransactionCapabilities get stateTransactionCapabilities =>
      StateTransactionCapabilities.unsupported;

  /// Mask transaction advancing selected generations.
  late final ReadyValidInterface<Logic> releaseMask;

  /// Generation to stamp for each allocation tag.
  late final List<Logic> allocationGenerations;

  /// Current registered generation for every bounded tag.
  late final List<Logic> currentGenerations;

  /// One current-generation result per observed identity.
  Logic get observedCurrent => output('observedCurrent');

  /// One identity-valid result after accepted same-cycle releases.
  Logic get observedCurrentAfterRelease =>
      output('observedCurrentAfterRelease');

  /// One invalid allocation-tag indication per allocation port.
  Logic get invalidAllocationTags => output('invalidAllocationTags');

  /// One invalid observed-tag indication per observation port.
  Logic get invalidObservedTags => output('invalidObservedTags');

  /// Creates a parallel tag-generation tracker.
  ///
  /// [storageImplementation] selects generation counter backing. By default
  /// counters use synthesizable flops.
  MultiTagGenerationTracker(
      {required Logic clk,
      required Logic reset,
      required ReadyValidInterface<Logic> releaseMask,
      required List<Logic> allocationTags,
      required List<GenerationalTag> observedIdentities,
      required this.capacity,
      required this.generationWidth,
      RegisterFileFunctor? storageImplementation,
      super.name = 'multi_tag_generation_tracker'})
      : allocationPortCount = allocationTags.length,
        observationPortCount = observedIdentities.length,
        super(
            definitionName: 'MultiTagGenerationTracker_'
                'C${capacity}_G${generationWidth}_'
                'A${allocationTags.length}_O${observedIdentities.length}_'
                'T${allocationTags.isEmpty ? 0 : allocationTags.first.width}'
                '${storageImplementation == null ? '' : '_'}'
                '${storageImplementation?.identity ?? ''}') {
    if (capacity < 1 || generationWidth < 1) {
      throw ArgumentError('Capacity and generation width must be positive.');
    }
    if (allocationPortCount < 1 || observationPortCount < 1) {
      throw ArgumentError(
          'Allocation and observation port counts must be positive.');
    }
    final minimumTagWidth = max(1, capacity.log2Ceil);
    final tagWidth = allocationTags.first.width;
    if (tagWidth < minimumTagWidth ||
        allocationTags.any((tag) => tag.width != tagWidth) ||
        observedIdentities.any((identity) =>
            identity.tag.width != tagWidth ||
            identity.generation.width != generationWidth) ||
        releaseMask.data.width != capacity) {
      throw ArgumentError(
          'Tag, generation, and release-mask shapes must match capacity.');
    }
    releaseMask.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localAllocationTags = [
      for (var port = 0; port < allocationPortCount; port++)
        addInput('allocationTag$port', allocationTags[port], width: tagWidth)
    ];
    final localObservedIdentities = [
      for (var port = 0; port < observationPortCount; port++)
        addTypedInput('observedIdentity$port', observedIdentities[port])
    ];
    this.releaseMask = addPairInterface(releaseMask, PairRole.consumer,
        uniquify: (original) => 'release_mask_$original');
    this.releaseMask.ready <= Const(1);

    currentGenerations = [
      for (var index = 0; index < capacity; index++)
        addOutput('currentGeneration$index', width: generationWidth)
    ];
    final generations = [
      for (var index = 0; index < capacity; index++)
        Logic(name: '${name}_generation_$index', width: generationWidth)
    ];
    final acceptedReleaseMask = mux(this.releaseMask.accepted,
            this.releaseMask.data, Const(0, width: capacity))
        .named('${name}_accepted_release_mask');
    final visibleGenerations = [
      for (var index = 0; index < capacity; index++)
        mux(
                acceptedReleaseMask[index],
                generations[index] + Const(1, width: generationWidth),
                generations[index])
            .named('${name}_visible_generation_$index')
    ];
    for (var index = 0; index < capacity; index++) {
      currentGenerations[index] <= generations[index];
    }

    final capacityFillsTagSpace = capacity == (1 << tagWidth);
    Logic inRange(Logic tag, String operation) => capacityFillsTagSpace
        ? Const(1)
        : tag
            .lt(Const(capacity, width: tagWidth))
            .named('${name}_${operation}_in_range');
    Logic selectGeneration(Logic tag, List<Logic> source, String operation) {
      var selected = source.first;
      for (var index = capacity - 1; index >= 0; index--) {
        selected = mux(tag.eq(index), source[index], selected);
      }
      return selected.named('${name}_${operation}_generation');
    }

    final invalidAllocationPorts = <Logic>[];
    allocationGenerations = [];
    for (var port = 0; port < allocationPortCount; port++) {
      final validTag = inRange(localAllocationTags[port], 'allocation_$port');
      final generation =
          addOutput('allocationGeneration$port', width: generationWidth);
      generation <=
          selectGeneration(localAllocationTags[port], visibleGenerations,
              'allocation_$port');
      allocationGenerations.add(generation);
      invalidAllocationPorts.add(~validTag);
    }

    final observedCurrentBits = <Logic>[];
    final observedCurrentAfterReleaseBits = <Logic>[];
    final invalidObservedPorts = <Logic>[];
    for (var port = 0; port < observationPortCount; port++) {
      final identity = localObservedIdentities[port];
      final validTag = inRange(identity.tag, 'observed_$port');
      final currentGeneration =
          selectGeneration(identity.tag, generations, 'observed_$port');
      final generationAfterRelease = selectGeneration(
          identity.tag, visibleGenerations, 'observed_after_release_$port');
      observedCurrentBits
          .add(validTag & identity.generation.eq(currentGeneration));
      observedCurrentAfterReleaseBits
          .add(validTag & identity.generation.eq(generationAfterRelease));
      invalidObservedPorts.add(~validTag);
    }
    addOutput('observedCurrent', width: observationPortCount) <=
        observedCurrentBits.rconcat();
    addOutput('observedCurrentAfterRelease', width: observationPortCount) <=
        observedCurrentAfterReleaseBits.rconcat();
    addOutput('invalidAllocationTags', width: allocationPortCount) <=
        invalidAllocationPorts.rconcat();
    addOutput('invalidObservedTags', width: observationPortCount) <=
        invalidObservedPorts.rconcat();

    final nextGenerations = storageImplementation == null
        ? generations
        : [
            for (var index = 0; index < capacity; index++)
              Logic(
                  name: '${name}_next_generation_$index',
                  width: generationWidth)
          ];
    final actions = [
      for (var index = 0; index < capacity; index++)
        If(acceptedReleaseMask[index], then: [
          nextGenerations[index] <
              generations[index] + Const(1, width: generationWidth)
        ])
    ];
    if (storageImplementation == null) {
      Sequential(
          localClk,
          reset: localReset,
          resetValues: {for (final generation in generations) generation: 0},
          actions);
    } else {
      Combinational([
        for (var index = 0; index < capacity; index++)
          nextGenerations[index] < generations[index],
        ...actions,
      ]);
      connectRegisterFileBank(
        clk: localClk,
        reset: localReset,
        current: generations,
        next: nextGenerations,
        resetValues: List.filled(
            capacity, LogicValue.filled(generationWidth, LogicValue.zero)),
        implementation: storageImplementation,
        name: '${name}_storage',
      );
    }
  }
}
