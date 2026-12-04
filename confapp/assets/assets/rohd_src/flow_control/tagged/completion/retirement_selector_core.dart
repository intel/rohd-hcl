// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// retirement_selector_core.dart
// Protocol-neutral ordered join of the oldest tag and a tagged completion.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Joins the oldest outstanding tag with a tagged completion beat.
///
/// The parent presents the oldest tag with `orderValid` and `orderTag`, and a
/// candidate completion beat with `completionValid` and `completion`. It owns
/// one action: `retire` takes the offered beat while [retirementValid] is
/// high. A `retire` offered while [retirementValid] is low is ignored, so a
/// parent may drive it from a consumer's readiness alone.
///
/// [retirementValid] is high while both are presented and their tags match,
/// and [retirement] passes `completion` through unchanged. Neither depends on
/// `retire`. A taken beat consumes the presented completion. Only a taken
/// final beat also releases the presented tag, as [canReleaseOrder] reports;
/// a non-final beat leaves that tag presented for the following beats.
///
/// [canTakeCompletion] depends combinationally on `retire`, `orderValid`, and
/// both tags, but not on `completionValid`, so a completion source may learn
/// that its beat would be taken before presenting it. [canReleaseOrder]
/// depends on every input, including `orderValid`.
///
/// The selector is combinational: it has no clock, reset, or storage, and
/// retains nothing between cycles.
///
/// `ReadyValidRetirementSelector` attaches this core to ready/valid
/// boundaries.
/// {@category Flow Control}
class RetirementSelector<LogicType extends Logic> extends Module {
  /// Width of the order and completion tags.
  final int tagWidth;

  /// High while a presented completion matches the presented oldest tag.
  Logic get retirementValid => output('retirementValid');

  /// The presented completion, meaningful while [retirementValid] is high.
  late final TaggedCompletion<LogicType> retirement;

  /// High when `retire` would take a completion carrying the oldest tag.
  Logic get canTakeCompletion => output('canTakeCompletion');

  /// High when `retire` takes a final beat, releasing the oldest tag.
  Logic get canReleaseOrder => output('canReleaseOrder');

  /// High when a completion is presented without an oldest tag.
  Logic get completionWithoutOrder => output('completionWithoutOrder');

  /// High when the presented completion does not match the oldest tag.
  Logic get tagMismatch => output('tagMismatch');

  /// Creates an ordered retirement join driven by a `retire` action.
  RetirementSelector({
    required Logic orderValid,
    required Logic orderTag,
    required Logic completionValid,
    required TaggedCompletion<LogicType> completion,
    required Logic retire,
    super.name = 'retirement_selector',
  })  : tagWidth = completion.tagWidth,
        super(
          definitionName: 'RetirementSelector_'
              'W${completion.data.width}_TW${completion.tagWidth}_'
              '${payloadShapeIdentity(completion)}',
        ) {
    if (orderTag.width != tagWidth) {
      throw ArgumentError('Order and completion tag widths must match.');
    }

    final localOrderValid = addInput('orderValid', orderValid);
    final localOrderTag = addInput('orderTag', orderTag, width: tagWidth);
    final localCompletionValid = addInput('completionValid', completionValid);
    final localCompletion = addTypedInput('completion', completion);
    final localRetire = addInput('retire', retire);

    final tagsMatch =
        localOrderTag.eq(localCompletion.tag).named('${name}_tags_match');
    addOutput('retirementValid') <=
        localOrderValid & localCompletionValid & tagsMatch;
    final retired =
        (retirementValid & localRetire).named('${name}_completion_retired');

    retirement = addTypedPayloadOutput(this, 'retirement', localCompletion)
      ..gets(localCompletion);
    addOutput('canTakeCompletion') <= localRetire & localOrderValid & tagsMatch;
    addOutput('canReleaseOrder') <= retired & localCompletion.finalBeat;
    addOutput('completionWithoutOrder') <=
        localCompletionValid & ~localOrderValid;
    addOutput('tagMismatch') <=
        localCompletionValid & localOrderValid & ~tagsMatch;
  }
}
