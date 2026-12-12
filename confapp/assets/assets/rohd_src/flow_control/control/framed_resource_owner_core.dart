// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// framed_resource_owner_core.dart
// Protocol-neutral ownership of one resource for a framed transaction.
//
// 2026 December 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/control/transaction_predicates.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A protocol-neutral owner of one externally allocated resource for the
/// length of a framed transaction.
///
/// The parent presents the current beat with `beatValid` and `beat`, which
/// `isFirst` and `isFinal` classify, and owns three actions:
///
/// - `transfer` moves the presented beat onward. It is taken while
///   [transferValid] is high.
/// - `allocate` offers the resource named by `allocatedResource`. The offer is
///   taken, as [acquireAccepted] reports, only while [canAllocate] is high and
///   only in a cycle whose `transfer` is taken, so the first beat of a frame
///   and its resource are taken together or not at all.
/// - `takeRelease` returns the retained resource [releaseResource]. It is
///   taken while [releaseValid] is high.
///
/// An action offered while its condition is low is ignored, so a parent may
/// hold `allocate` asserted and may drive `transfer` and `takeRelease` from
/// a boundary's valid and ready signals.
///
/// An idle owner lets only a first beat transfer, and only with `allocate`.
/// That transfer captures the resource. Later beats transfer under the
/// retained resource until a taken final beat, which may be the first beat
/// itself, ends the frame. The resource is then offered for release, and the
/// owner refuses the next frame until `takeRelease` is taken.
///
/// With `completion` supplied, a taken final beat stops further transfers
/// but the release is offered only once `completion` is asserted, in the
/// cycle of that beat or later. While asserted, `cancel` blocks every
/// transfer and allocation, and it moves an owner that is forwarding or
/// awaiting `completion` to release, as [cancelled] reports.
///
/// [canTransfer] depends combinationally on `beat`, `allocate`, and `cancel`
/// but not on `beatValid`; [transferValid] is [canTransfer] qualified by
/// `beatValid`. [canAllocate] depends combinationally on `beatValid`, `beat`,
/// and `cancel` but not on `allocate` or `transfer`. [resource] passes
/// `allocatedResource` through while idle. [releaseValid] and
/// [releaseResource] come from registered state alone.
///
/// Synchronous `reset` returns the owner to idle without offering a release.
/// The owner neither stores nor forwards `beat`.
///
/// `ReadyValidFramedResourceOwner` attaches this core to ready/valid
/// boundaries.
/// {@category Flow Control}
class FramedResourceOwner<LogicType extends Logic> extends Module {
  /// Number of resource identities `allocatedResource` can name.
  final int resourceCount;

  /// Width required to identify every resource.
  final int resourceWidth;

  /// High when the owner would let a presented beat transfer.
  Logic get canTransfer => output('canTransfer');

  /// High while the presented beat would be moved by `transfer`.
  Logic get transferValid => output('transferValid');

  /// High while the presented beat starts a frame that can take a resource.
  Logic get canAllocate => output('canAllocate');

  /// High while [releaseResource] awaits `takeRelease`.
  Logic get releaseValid => output('releaseValid');

  /// Retained resource offered for release.
  Logic get releaseResource => output('releaseResource');

  /// Resource associated with the presented beat.
  Logic get resource => output('resource');

  /// High while a resource is retained, including while it awaits release.
  Logic get ownershipActive => output('ownershipActive');

  /// Pulses when a first beat and its offered resource are taken together.
  Logic get acquireAccepted => output('acquireAccepted');

  /// Pulses when a taken beat ends the framed transaction.
  Logic get finalAccepted => output('finalAccepted');

  /// Pulses when `takeRelease` is taken.
  Logic get releaseAccepted => output('releaseAccepted');

  /// Pulses when `cancel` converts active ownership into a release.
  Logic get cancelled => output('cancelled');

  /// High for a non-first beat presented without ownership.
  Logic get bodyWithoutOwnership => output('bodyWithoutOwnership');

  /// High for a first beat presented while another frame is forwarding.
  Logic get nestedFirst => output('nestedFirst');

  /// Creates a resource owner driven by `transfer`, `allocate`, and
  /// `takeRelease` actions.
  FramedResourceOwner({
    required Logic clk,
    required Logic reset,
    required Logic beatValid,
    required LogicType beat,
    required Logic transfer,
    required Logic allocate,
    required Logic allocatedResource,
    required Logic takeRelease,
    required this.resourceCount,
    required TransactionStartPredicate<LogicType> isFirst,
    required TransactionCompletionPredicate<LogicType> isFinal,
    Logic? cancel,
    Logic? completion,
    super.name = 'framed_resource_owner',
  })  : resourceWidth = max(1, resourceCount.log2Ceil),
        super(
          definitionName: 'FramedResourceOwner_R${resourceCount}_'
              '${cancel == null ? 'NoCancel' : 'Cancel'}_'
              '${completion == null ? 'Immediate' : 'Deferred'}_'
              '${payloadShapesIdentity([beat])}',
        ) {
    if (resourceCount < 1) {
      throw ArgumentError.value(
          resourceCount, 'resourceCount', 'Must be positive.');
    }
    if (allocatedResource.width != resourceWidth) {
      throw ArgumentError(
          'allocatedResource must be $resourceWidth bits wide.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localCancel = cancel == null ? Const(0) : addInput('cancel', cancel);
    final deferredCompletion = completion != null;
    final localCompletion =
        completion == null ? Const(0) : addInput('completion', completion);
    final localBeatValid = addInput('beatValid', beatValid);
    final localBeat = addTypedInput('beat', beat);
    final localTransfer = addInput('transfer', transfer);
    final localAllocate = addInput('allocate', allocate);
    final localResource =
        addInput('allocatedResource', allocatedResource, width: resourceWidth);
    final localTakeRelease = addInput('takeRelease', takeRelease);
    addOutput('canTransfer');
    addOutput('transferValid');
    addOutput('canAllocate');
    addOutput('releaseValid');
    addOutput('releaseResource', width: resourceWidth);
    addOutput('resource', width: resourceWidth);
    addOutput('ownershipActive');
    addOutput('acquireAccepted');
    addOutput('finalAccepted');
    addOutput('releaseAccepted');
    addOutput('cancelled');
    addOutput('bodyWithoutOwnership');
    addOutput('nestedFirst');

    // State encoding: 0 idle, 1 forwarding, 2 draining, 3 releasing.
    final state = Logic(name: '${name}_state', width: 2);
    final retainedResource =
        Logic(name: '${name}_retained_resource', width: resourceWidth);
    final idle = state.eq(0).named('${name}_idle');
    final forwarding = state.eq(1).named('${name}_forwarding');
    final draining = state.eq(2).named('${name}_draining');
    final releasing = state.eq(3).named('${name}_releasing');
    final first = isFirst(localBeat).named('${name}_first');
    final finalBeat = isFinal(localBeat).named('${name}_final');
    if (first.width != 1 || finalBeat.width != 1) {
      throw ArgumentError('Framing predicates must return one-bit logic.');
    }

    final idleMayForward =
        (idle & first & localAllocate).named('${name}_idle_may_forward');
    final ownedMayForward =
        (forwarding & ~first).named('${name}_owned_may_forward');
    final mayForward = ((idleMayForward | ownedMayForward) & ~localCancel)
        .named('${name}_may_forward');
    canTransfer <= mayForward;
    transferValid <= localBeatValid & mayForward;
    canAllocate <= idle & first & localBeatValid & ~localCancel;
    releaseValid <= releasing;
    releaseResource <= retainedResource;

    final transferTaken =
        (localTransfer & transferValid).named('${name}_transfer_taken');
    final releaseTaken =
        (localTakeRelease & releaseValid).named('${name}_release_taken');
    acquireAccepted <= localAllocate & canAllocate & transferTaken;
    finalAccepted <= transferTaken & finalBeat;
    releaseAccepted <= releaseTaken;
    cancelled <= localCancel & (forwarding | draining);
    ownershipActive <= forwarding | draining | releasing;
    resource <= mux(idle, localResource, retainedResource);
    bodyWithoutOwnership <= localBeatValid & idle & ~first;
    nestedFirst <= localBeatValid & forwarding & first;

    Logic encoded(int value) => Logic.from(Const(value, width: 2));
    final afterFinal = deferredCompletion
        ? mux(localCompletion, encoded(3), encoded(2))
        : encoded(3);
    Sequential(localClk, reset: localReset, resetValues: {
      state: 0,
      retainedResource: 0,
    }, [
      If(localCancel & (forwarding | draining), then: [
        state < 3,
      ], orElse: [
        If(idle & transferTaken, then: [
          retainedResource < localResource,
          state < mux(finalBeat, afterFinal, encoded(1)),
        ]),
        If(forwarding & transferTaken & finalBeat, then: [
          state < afterFinal,
        ]),
        If(draining & localCompletion, then: [
          state < 3,
        ]),
      ]),
      If(releasing & releaseTaken, then: [
        state < 0,
      ]),
    ]);
  }
}
