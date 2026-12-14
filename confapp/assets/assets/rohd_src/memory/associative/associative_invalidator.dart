// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// associative_invalidator.dart
// Protocol-neutral sequencing of associative-entry invalidation.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A request to invalidate selected associative-memory entries.
/// {@category Memory}
class AssociativeInvalidationRequest extends LogicStructure {
  /// One bit per entry to invalidate.
  Logic get entryMask => elements[0];

  /// Requests invalidation of every entry, independent of [entryMask].
  Logic get invalidateAll => elements[1];

  /// Creates an associative invalidation request shape.
  AssociativeInvalidationRequest({
    required int entryCount,
    String name = 'associativeInvalidationRequest',
  }) : super([
          Logic(name: 'entryMask', width: entryCount),
          Logic(name: 'invalidateAll'),
        ], name: name);

  AssociativeInvalidationRequest._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  /// Makes a copy with the same shape.
  @override
  AssociativeInvalidationRequest clone({String? name}) =>
      AssociativeInvalidationRequest._clone(this, name: name);
}

/// Converts an entry mask into ordered indexed invalidations.
///
/// Offer a request with `load`; it is accepted while [canLoad] is high, as
/// reported by [loadAccepted]. Each selected entry is then offered in
/// ascending index order through [updateValid] and [updateIndex]. After the
/// last update, or immediately for an empty request, [completionValid] goes
/// high. No new request is accepted while updates or a completion are
/// pending.
///
/// How long an update and the completion are presented is chosen when the
/// core is generated, by `advance` and `consumeCompletion`. With a runtime
/// control, the update or completion stays stable until that action takes
/// it. With the control omitted or fixed true, its consumer is scheduled:
/// each update is presented for one cycle, so updates issue one per cycle,
/// and the completion is a one-cycle pulse. The core then has no input for
/// that control. It behaves as the retained form does when the action is
/// always asserted.
/// {@category Memory}
class AssociativeInvalidator extends Module {
  /// Number of addressable associative entries.
  final int entryCount;

  /// Whether each update is retained until a runtime `advance` action.
  final bool retainsUpdate;

  /// Whether the completion is retained until a runtime `consumeCompletion`
  /// action.
  final bool retainsCompletion;

  /// Completion semantics implemented by this sequencer.
  final AssociativeBulkOperationCompletion completionMode =
      AssociativeBulkOperationCompletion.afterAllUpdates;

  /// High when an offered request would be accepted.
  Logic get canLoad => output('canLoad');

  /// High when the offered request is accepted on this clock edge.
  Logic get loadAccepted => output('loadAccepted');

  /// High while [updateIndex] names an entry to invalidate.
  Logic get updateValid => output('updateValid');

  /// Lowest pending entry to invalidate.
  Logic get updateIndex => output('updateIndex');

  /// High while a completion awaits `consumeCompletion`.
  Logic get completionValid => output('completionValid');

  /// High while invalidation updates remain to be acknowledged.
  Logic get busy => output('busy');

  /// Creates an invalidation sequencer whose [entryCount] is the width of
  /// the request's entry mask.
  AssociativeInvalidator({
    required Logic clk,
    required Logic reset,
    required Logic load,
    required AssociativeInvalidationRequest request,
    StaticOrRuntimeParameter? advance,
    StaticOrRuntimeParameter? consumeCompletion,
    super.name = 'associative_invalidator',
  })  : entryCount = request.entryMask.width,
        retainsUpdate = transferIsRetained(advance),
        retainsCompletion = transferIsRetained(consumeCompletion),
        super(
            definitionName: 'AssociativeInvalidator_E${request.entryMask.width}'
                '${scheduledTransferSuffix(advance, 'ScheduledUpdates')}'
                '${scheduledTransferSuffix(
          consumeCompletion,
          'ScheduledCompletion',
        )}') {
    if (entryCount <= 0) {
      throw ArgumentError.value(entryCount, 'entryCount', 'Must be positive.');
    }
    final indexWidth = max(1, entryCount.log2Ceil);
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    load = addInput('load', load);
    // Each is null for a scheduled consumer, which is never waited for.
    final advanceAction =
        resolveTransferControl(advance, name: 'advance').getRuntimeInput(this);
    final completionAction =
        resolveTransferControl(consumeCompletion, name: 'consumeCompletion')
            .getRuntimeInput(this);
    final localRequest = addTypedInput('request', request);

    final pendingMask = Logic(name: '${name}_pending_mask', width: entryCount);
    final active = Logic(name: '${name}_active');
    final completion = Logic(name: '${name}_completion');
    final lowest =
        RecursivePriorityEncoder(pendingMask, name: '${name}_lowest_pending')
            .out;
    final remainingMask =
        (pendingMask & (pendingMask - Const(1, width: entryCount)))
            .named('${name}_remaining_mask');
    final requested = (localRequest.entryMask |
            localRequest.invalidateAll.replicate(entryCount))
        .named('${name}_requested_mask');

    final loadTaken =
        (load & ~active & ~completion & ~reset).named('${name}_load_taken');
    final advanceTaken = advanceAction == null
        ? active
        : (advanceAction & active).named('${name}_advance_taken');
    final completionTaken = completionAction == null
        ? completion
        : (completionAction & completion).named('${name}_completion_taken');

    addOutput('canLoad') <= ~active & ~completion & ~reset;
    addOutput('loadAccepted') <= loadTaken;
    addOutput('updateValid') <= active;
    addOutput('updateIndex', width: indexWidth) <=
        (lowest.width >= indexWidth
            ? lowest.getRange(0, indexWidth)
            : lowest.zeroExtend(indexWidth));
    addOutput('completionValid') <= completion;
    addOutput('busy') <= active;

    Sequential(clk, reset: reset, resetValues: {
      pendingMask: 0,
      active: 0,
      completion: 0,
    }, [
      If(completionTaken, then: [completion < 0]),
      If(loadTaken, then: [
        pendingMask < requested,
        If(requested.or(), then: [active < 1], orElse: [completion < 1]),
      ]),
      If(advanceTaken, then: [
        pendingMask < remainingMask,
        If(remainingMask.or(), orElse: [active < 0, completion < 1]),
      ]),
    ]);
  }
}
