// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// generation_tagged_reference.dart
// Generation-safe references into reusable indexed storage.
//
// 2026 September 4
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';

/// A reference to an indexed slot together with its reuse generation.
///
/// A consumer must accept the reference only when both [index] is live and
/// [generation] matches the generation retained by the referenced storage.
/// This prevents a stale active-list, replay, or LSQ reference from observing
/// a newly reused slot.
/// {@category Flow Control}
class GenerationTaggedReference extends LogicStructure {
  /// Referenced slot index.
  Logic get index => elements[0];

  /// Reuse generation associated with [index].
  Logic get generation => elements[1];

  /// Width of [index].
  final int indexWidth;

  /// Width of [generation].
  final int generationWidth;

  /// Creates a generation-safe indexed reference.
  GenerationTaggedReference({
    required this.indexWidth,
    required this.generationWidth,
    String name = 'generation_tagged_reference',
  }) : super([
          Logic(name: 'index', width: indexWidth),
          Logic(name: 'generation', width: generationWidth),
        ], name: name) {
    if (indexWidth < 1 || generationWidth < 1) {
      throw ArgumentError('Reference widths must be positive.');
    }
  }

  GenerationTaggedReference._clone(LogicStructure original, this.indexWidth,
      this.generationWidth, String? name)
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  GenerationTaggedReference clone({String? name}) =>
      GenerationTaggedReference._clone(this, indexWidth, generationWidth, name);
}

/// Validates generation-tagged references against indexed live state.
///
/// [liveGenerations] and [liveMask] are supplied by the owning indexed storage.
/// The validator is deliberately stateless, so it can be used with inline
/// metadata, indirect reservation-station payloads, or memory-backed tables.
/// {@category Flow Control}
class GenerationTaggedReferenceValidator extends Module {
  /// Number of referenced slots.
  final int capacity;

  /// Width of the slot index.
  final int indexWidth;

  /// Width of the reuse generation.
  final int generationWidth;

  /// Reference being checked.
  late final GenerationTaggedReference reference;

  /// Current generation for each slot.
  late final List<Logic> liveGenerations;

  /// One bit per live slot.
  late final Logic liveMask;

  /// High when the reference identifies a live slot with a matching generation.
  Logic get valid => output('valid');

  /// High when the index is in range but the slot is dead or generation-stale.
  Logic get stale => output('stale');

  /// High when the index is outside the configured slot domain.
  Logic get invalidIndex => output('invalidIndex');

  /// Creates a combinational generation-reference validator.
  GenerationTaggedReferenceValidator({
    required GenerationTaggedReference reference,
    required List<Logic> liveGenerations,
    required Logic liveMask,
    super.name = 'generation_tagged_reference_validator',
  })  : capacity = liveGenerations.length,
        indexWidth = reference.indexWidth,
        generationWidth = reference.generationWidth,
        super(
          definitionName: 'GenerationTaggedReferenceValidator_'
              'C${liveGenerations.length}_I${reference.indexWidth}_'
              'G${reference.generationWidth}',
        ) {
    if (liveGenerations.isEmpty ||
        liveMask.width != liveGenerations.length ||
        liveGenerations.any((entry) => entry.width != generationWidth)) {
      throw ArgumentError('Live generations and live mask must have matching '
          'positive dimensions.');
    }
    final requiredIndexWidth = max(1, capacity.log2Ceil);
    if (indexWidth < requiredIndexWidth) {
      throw ArgumentError('Reference index cannot represent the slot domain.');
    }

    this.reference = addTypedInput('reference', reference);
    this.liveGenerations = [
      for (var index = 0; index < liveGenerations.length; index++)
        addInput('liveGeneration$index', liveGenerations[index],
            width: generationWidth)
    ];
    this.liveMask = addInput('liveMask', liveMask, width: capacity);
    addOutput('valid');
    addOutput('stale');
    addOutput('invalidIndex');

    final indexWidthForCompare = max(indexWidth + 1, (capacity + 1).log2Ceil);
    final inRange = this
        .reference
        .index
        .zeroExtend(indexWidthForCompare)
        .lt(Const(capacity, width: indexWidthForCompare));
    Logic selectedGeneration = Const(0, width: generationWidth);
    Logic selectedLive = Const(0);
    for (var index = capacity - 1; index >= 0; index--) {
      selectedGeneration = mux(this.reference.index.eq(index),
          this.liveGenerations[index], selectedGeneration);
      selectedLive = mux(
          this.reference.index.eq(index), this.liveMask[index], selectedLive);
    }
    final matchesGeneration = selectedGeneration.eq(this.reference.generation);
    valid <= inRange & selectedLive & matchesGeneration;
    invalidIndex <= ~inRange;
    stale <= inRange & ~(selectedLive & matchesGeneration);
  }
}
