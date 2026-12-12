// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_retirement_selector.dart
// Ordered retirement join for tokens and tagged completions.
//
// 2026 August 30
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/completion/retirement_selector_core.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Ready/valid shell for [RetirementSelector].
///
/// Retires tagged completion beats against the oldest accepted tag. Non-final
/// beats leave [order] at its head. An accepted final beat consumes both the
/// completion and order token atomically.
/// {@category Flow Control}
class ReadyValidRetirementSelector<LogicType extends Logic> extends Module {
  /// Oldest-to-youngest tag stream.
  late final ReadyValidInterface<Logic> order;

  /// Completion stream selected for the current [order] tag.
  late final ReadyValidInterface<TaggedCompletion<LogicType>> completion;

  /// Completion beats retired in accepted order.
  late final IrrevocableReadyValidInterface<TaggedCompletion<LogicType>>
      downstream;

  /// High when a completion is offered without an order token.
  Logic get completionWithoutOrder => output('completionWithoutOrder');

  /// High when the offered completion does not match the oldest tag.
  Logic get tagMismatch => output('tagMismatch');

  /// Creates an ordered retirement selector.
  ReadyValidRetirementSelector({
    required ReadyValidInterface<Logic> order,
    required ReadyValidInterface<TaggedCompletion<LogicType>> completion,
    required ReadyValidInterface<TaggedCompletion<LogicType>> downstream,
    super.name = 'ready_valid_retirement_selector',
  }) : super(
          definitionName: 'ReadyValidRetirementSelector_'
              'W${completion.data.data.width}_TW${completion.data.tag.width}_'
              '${payloadShapesIdentity([completion.data, downstream.data])}',
        ) {
    if (order.data.width != completion.data.tag.width ||
        downstream.data.tag.width != completion.data.tag.width ||
        !rohdPayloadsCompatible([completion.data.data, downstream.data.data],
            ignoreConstantNames: true)) {
      throw ArgumentError('Order and completion tag widths and downstream '
          'completion shape must match.');
    }
    order.requireProviderComposableWith(ReadyValidContract.irrevocable,
        consumerName: '$name order');
    completion.requireProviderComposableWith(ReadyValidContract.irrevocable,
        consumerName: '$name completion');
    downstream.requireConsumerComposableWith(ReadyValidContract.readyAndValid,
        providerName: name);

    this.order = addPairInterface(order, PairRole.consumer,
        uniquify: (original) => 'order_$original');
    this.completion = addPairInterface(completion, PairRole.consumer,
        uniquify: (original) => 'completion_$original');
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<TaggedCompletion<LogicType>>(
          downstream.data.cloneTyped()),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    final orderValid = Logic(name: '${name}_order_valid');
    final orderTag = cloneInterfacePayload(this.order.data);
    final completionValid = Logic(name: '${name}_completion_valid');
    final completionData = cloneTypedPayload(this.completion.data);
    final retire = Logic(name: '${name}_retire');
    final core = RetirementSelector<LogicType>(
      orderValid: orderValid,
      orderTag: orderTag,
      completionValid: completionValid,
      completion: completionData,
      retire: retire,
      name: '${name}_core',
    );

    // Nothing is retained: each boundary's condition is the core's join of
    // the other two, so the three handshakes complete in the same cycle.
    ReadyValidIngressAttachmentPolicy<Logic>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    ).attach(
      upstream: this.order,
      canAccept: core.canReleaseOrder,
      accept: orderValid,
      payload: orderTag,
    );
    ReadyValidIngressAttachmentPolicy<TaggedCompletion<LogicType>>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    ).attach(
      upstream: this.completion,
      canAccept: core.canTakeCompletion,
      accept: completionValid,
      payload: completionData,
    );
    final offer = cloneTypedPayload(this.downstream.data);
    connectPackedPayload(offer.data, core.retirement.data.packed);
    offer.tag <= core.retirement.tag;
    offer.finalBeat <= core.retirement.finalBeat;
    ReadyValidEgressAttachmentPolicy<TaggedCompletion<LogicType>>(
      requiresRetention: false,
      coreGatesTransfer: true,
    ).attach(
      downstream: this.downstream,
      offerValid: core.retirementValid,
      payload: offer,
      transfer: retire,
    );

    addOutput('completionWithoutOrder') <= core.completionWithoutOrder;
    addOutput('tagMismatch') <= core.tagMismatch;
  }
}
