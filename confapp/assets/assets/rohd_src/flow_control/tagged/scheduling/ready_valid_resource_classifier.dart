// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_resource_classifier.dart
// Typed request classification into reusable resource pools.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

export 'resource_classifier.dart' show ResourceSelectionGenerator;

/// Classifies tagged ready/valid requests into resource-tagged transactions.
///
/// `selectionGenerator` typically classifies an address into a target range
/// but can use any typed request fields. The selected resource is forwarded
/// with the request key; invalid zero- or multi-hit selections remain visible
/// to downstream policy and are reported through its diagnostic outputs.
///
/// This shell owns only transparent ready/valid transfer and diagnostic
/// qualification. [ResourceClassifier] owns classification and encoding;
/// request data and tags pass through without transformation or storage.
/// {@category Flow Control}
class ReadyValidResourceClassifier<LogicType extends Logic> extends Module {
  /// Number of resources the classifier may select.
  final int resourceCount;

  /// Tagged input requests.
  late final ReadyValidInterface<Tagged<LogicType>> upstream;

  /// Requests annotated with their classified resource.
  late final ReadyValidInterface<ResourceTransaction<LogicType>> downstream;

  /// High for a valid input matching no resource.
  Logic get noMatch => output('noMatch');

  /// High for a valid input matching more than one resource.
  Logic get multipleMatch => output('multipleMatch');

  /// Creates a transparent typed resource classifier.
  ///
  /// [selectionName] identifies the caller's [selectionGenerator] policy in
  /// both generated definitions.
  ReadyValidResourceClassifier({
    required ReadyValidInterface<Tagged<LogicType>> upstream,
    required ReadyValidInterface<ResourceTransaction<LogicType>> downstream,
    required this.resourceCount,
    required ResourceSelectionGenerator<LogicType> selectionGenerator,
    required String selectionName,
    String name = 'ready_valid_resource_classifier',
  }) : super(
          definitionName: 'ReadyValidResourceClassifier_N${resourceCount}_'
              '${upstream.data.data.name}_'
              '${readableSchemaName(selectionName)}_'
              '${payloadShapesIdentity([upstream.data, downstream.data])}',
          name: name,
        ) {
    if (resourceCount < 1) {
      throw ArgumentError.value(
        resourceCount,
        'resourceCount',
        'Must be positive.',
      );
    }
    if (downstream.data.resourceCount != resourceCount ||
        downstream.data.tag.width != upstream.data.tag.width) {
      throw ArgumentError(
        'Downstream resource count and tag width must match '
        'the classifier input.',
      );
    }
    if (!rohdPayloadsCompatible([upstream.data.data, downstream.data.data],
        ignoreConstantNames: true)) {
      throw ArgumentError('Classifier request payloads must be compatible.');
    }
    upstream.requireProviderComposableWith(
      downstream.contract,
      consumerName: name,
    );
    this.upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    this.downstream = addPairInterface(
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    addOutput('noMatch');
    addOutput('multipleMatch');

    final classifier = ResourceClassifier<LogicType>(
      request: this.upstream.data.data,
      resourceCount: resourceCount,
      selectionGenerator: selectionGenerator,
      selectionName: selectionName,
      name: '${name}_classifier',
    );

    this.upstream.ready <= this.downstream.ready;
    this.downstream.valid <= this.upstream.valid;
    this.downstream.data.data <= this.upstream.data.data;
    this.downstream.data.tag <= this.upstream.data.tag;
    this.downstream.data.resource <= classifier.resource;
    noMatch <= this.upstream.valid & classifier.noMatch;
    multipleMatch <= this.upstream.valid & classifier.multipleMatch;
  }
}
