// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_associative_invalidator.dart
// Backpressure-safe associative-entry invalidation sequencer.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A ready/valid shell around [AssociativeInvalidator].
///
/// Entries are emitted in ascending index order. Both updates and completion
/// are irrevocable and remain stable under backpressure. The request channel
/// accepts no new mask until the prior completion token is consumed. An
/// all-zero mask produces a completion without issuing an update.
/// {@category Memory}
class ReadyValidAssociativeInvalidator extends Module {
  /// Number of addressable associative entries.
  final int entryCount;

  /// Width of an associative key.
  final int keyWidth;

  /// Completion semantics implemented by this sequencer.
  final AssociativeBulkOperationCompletion completionMode =
      AssociativeBulkOperationCompletion.afterAllUpdates;

  /// Invalidation-mask request channel.
  late final ReadyValidInterface<AssociativeInvalidationRequest> request;

  /// Indexed invalidation updates.
  late final IrrevocableReadyValidInterface<AssociativeUpdateRequest> updates;

  /// Completion token for each accepted invalidation request.
  late final IrrevocableReadyValidInterface<Logic> completion;

  /// High while invalidation updates remain to be accepted.
  Logic get busy => output('busy');

  /// Creates an associative invalidation sequencer.
  ReadyValidAssociativeInvalidator({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<AssociativeInvalidationRequest> request,
    required IrrevocableReadyValidInterface<AssociativeUpdateRequest> updates,
    required IrrevocableReadyValidInterface<Logic> completion,
    required this.entryCount,
    required this.keyWidth,
    super.name = 'ready_valid_associative_invalidator',
  }) : super(
          definitionName:
              'ReadyValidAssociativeInvalidator_E${entryCount}_K$keyWidth',
        ) {
    if (entryCount <= 0) {
      throw ArgumentError.value(entryCount, 'entryCount', 'Must be positive.');
    }
    final indexWidth = max(1, entryCount.log2Ceil);
    if (request.data.entryMask.width != entryCount ||
        updates.data.index.width != indexWidth ||
        updates.data.key.width != keyWidth ||
        completion.data.width != 1) {
      throw ArgumentError(
          'Invalidation request, update, and completion shapes must match.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.request = addPairInterface(request, PairRole.consumer,
        uniquify: (original) => 'request_$original');
    this.updates = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<AssociativeUpdateRequest>(
          updates.data.clone()),
      updates,
      PairRole.provider,
      uniquify: (original) => 'update_$original',
    );
    this.completion = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<Logic>(completion.data.clone()),
      completion,
      PairRole.provider,
      uniquify: (original) => 'completion_$original',
    );

    final load = Logic(name: '${name}_load');
    final loaded = this.request.data.cloneTyped(name: '${name}_request');
    final advance = Logic(name: '${name}_advance');
    final consumeCompletion = Logic(name: '${name}_consume_completion');
    final updateEgress =
        ReadyValidEgressAttachmentPolicy<AssociativeUpdateRequest>();
    final completionEgress =
        ReadyValidEgressAttachmentPolicy<Logic>(coreGatesTransfer: true);
    final core = AssociativeInvalidator(
      clk: localClk,
      reset: localReset,
      load: load,
      request: loaded,
      advance: updateEgress.transferControl(advance, name: 'advance'),
      consumeCompletion: completionEgress.transferControl(consumeCompletion,
          name: 'consumeCompletion'),
      name: '${name}_core',
    );
    // The core qualifies the request and the completion itself.
    ReadyValidIngressAttachmentPolicy<AssociativeInvalidationRequest>(
      supportsSameCycleReplacement: false,
      storageDepth: 1,
      coreGatesAccept: true,
    ).attach(
      upstream: this.request,
      canAccept: core.canLoad,
      accept: load,
      payload: loaded,
    );
    final update = this.updates.data.cloneTyped(name: '${name}_update');
    update.index <= core.updateIndex;
    update.key <= Const(0, width: keyWidth);
    update.entryValid <= Const(0);
    updateEgress.attach(
      downstream: this.updates,
      offerValid: core.updateValid,
      payload: update,
      transfer: advance,
    );
    completionEgress.attach(
      downstream: this.completion,
      offerValid: core.completionValid,
      payload: Const(1),
      transfer: consumeCompletion,
    );
    addOutput('busy') <= core.busy;
  }
}
