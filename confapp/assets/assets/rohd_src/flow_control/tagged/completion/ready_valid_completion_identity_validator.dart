// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_completion_identity_validator.dart
// Ready/valid completion identity validation.
//
// 2026 September 6
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Projects a completion payload onto its reusable storage identity.
///
/// The returned fields are copied into an internal
/// [GenerationTaggedReference], so the extractor should only depend on the
/// supplied completion payload and not on external storage state.
typedef CompletionIdentityExtractor<CompletionType extends Logic> = ({
  Logic index,
  Logic generation,
})
    Function(CompletionType completion);

/// Filters stale or dead generation-qualified completions.
///
/// The validator consumes an invalid completion without waiting for the
/// downstream consumer, while valid completions follow the downstream ready
/// signal. [liveGenerations] and [liveMask] are explicit inputs from the
/// owning storage; they are not captured through a callback or a child-module
/// closure.
///
/// This boundary is combinational. It does not retain completion data, reject
/// replay keys, or decide whether a valid completion updates storage. Those
/// policies remain with the surrounding completion adapter and table.
///
/// {@category Flow Control}
class ReadyValidCompletionIdentityValidator<CompletionType extends Logic>
    extends Module {
  /// Completion stream consumed by the validator.
  late final ReadyValidInterface<CompletionType> upstream;

  /// Completion stream with stale or dead identities suppressed.
  late final ReadyValidInterface<CompletionType> downstream;

  /// Internal generation-qualified reference checked by [validator].
  late final GenerationTaggedReference reference;

  /// Stateless generation validator used by this boundary.
  late final GenerationTaggedReferenceValidator validator;

  /// Current generation observation for each indexed slot.
  late final List<Logic> liveGenerations;

  /// Live-slot mask for the indexed completion storage.
  late final Logic liveMask;

  /// High when the current upstream identity is live and generation-matched.
  Logic get identityValid => output('identityValid');

  /// High when a valid completion passed through and was accepted downstream.
  Logic get accepted => output('accepted');

  /// Pulses when an accepted upstream completion is stale or dead.
  Logic get stale => output('stale');

  /// Pulses when an accepted upstream completion has an out-of-range index.
  Logic get invalidIndex => output('invalidIndex');

  /// Creates a combinational completion identity validator.
  ReadyValidCompletionIdentityValidator({
    required ReadyValidInterface<CompletionType> upstream,
    required ReadyValidInterface<CompletionType> downstream,
    required List<Logic> liveGenerations,
    required Logic liveMask,
    required CompletionIdentityExtractor<CompletionType> identityOf,
    super.name = 'ready_valid_completion_identity_validator',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'ReadyValidCompletionIdentityValidator_C${liveGenerations.length}_'
            'W${upstream.data.width}_',
            [upstream.data, downstream.data],
          ),
        ) {
    if (liveGenerations.isEmpty || liveMask.width != liveGenerations.length) {
      throw ArgumentError(
          'Live generations and live mask must have matching dimensions.');
    }
    downstream.validatePayloadCompatibility(upstream.data);
    upstream.requireProviderComposableWith(
      ReadyValidContract.readyAndValid,
      consumerName: name,
    );

    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    final identity = identityOf(this.upstream.data);
    if (identity.index.width < 1 || identity.generation.width < 1) {
      throw ArgumentError('Completion identity fields must be non-empty.');
    }
    if (liveGenerations
        .any((generation) => generation.width != identity.generation.width)) {
      throw ArgumentError(
          'Live generations must match the completion generation width.');
    }
    final referencePrototype = GenerationTaggedReference(
      indexWidth: identity.index.width,
      generationWidth: identity.generation.width,
      name: 'completionIdentity',
    );
    reference = addTypedOutput('reference', referencePrototype.clone);
    reference.index <= identity.index;
    reference.generation <= identity.generation;
    this.liveGenerations = [
      for (var index = 0; index < liveGenerations.length; index++)
        addInput(
          'liveGeneration$index',
          liveGenerations[index],
          width: identity.generation.width,
        ),
    ];
    this.liveMask =
        addInput('liveMask', liveMask, width: liveGenerations.length);
    validator = GenerationTaggedReferenceValidator(
      reference: reference,
      liveGenerations: this.liveGenerations,
      liveMask: this.liveMask,
      name: 'completion_identity_reference_validator',
    );

    downstream.requireConsumerComposableWith(
      ReadyValidContract.readyAndValid,
      providerName: name,
    );
    this.downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');
    addOutput('identityValid');
    addOutput('accepted');
    addOutput('stale');
    addOutput('invalidIndex');

    this.upstream.ready <=
        mux(validator.valid, this.downstream.ready, Const(1));
    this.downstream.valid <= this.upstream.valid & validator.valid;
    this.downstream.data <= this.upstream.data;
    identityValid <= validator.valid;
    accepted <= this.upstream.valid & validator.valid & this.downstream.ready;
    stale <= this.upstream.valid & validator.stale;
    invalidIndex <= this.upstream.valid & validator.invalidIndex;
  }
}
