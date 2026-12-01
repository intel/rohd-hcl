// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_framed_resource_owner.dart
// Packet-scoped ownership of an externally allocated resource.
//
// 2026 September 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Identifies the first beat of a framed ready/valid transaction.
///
/// The predicate is interpreted only while no resource is owned. It must be a
/// pure projection of [data] and must not advance state while traffic stalls.
typedef TransactionStartPredicate<LogicType extends Logic> = Logic Function(
    LogicType data);

/// Owns one externally allocated resource for a complete framed transaction.
///
/// An idle owner accepts only a beat selected by `isFirst` and only while
/// [allocation] offers a resource. The accepted first beat captures that
/// resource. Body beats then forward under the retained ownership until an
/// accepted beat selected by `isFinal` moves the owner into release.
///
/// [release] retains the resource identity until the external allocator or
/// lifecycle controller accepts it. Backpressuring [release] therefore models
/// delayed release conditions such as waiting for a tail credit. [cancel]
/// stops forwarding and releases an active resource without accepting another
/// beat.
///
/// When [completion] is supplied, accepting a final beat stops further
/// forwarding but retains ownership until [completion] is asserted. This lets a
/// downstream pipeline accept a tail before the tail reaches its externally
/// visible completion point. Omitting [completion] preserves immediate release
/// after final-beat acceptance.
///
/// The component does not interpret route, packet, VC, or credit metadata.
/// Callers supply the framing predicates and the resource allocator.
/// {@category Flow Control}
class ReadyValidFramedResourceOwner<LogicType extends Logic> extends Module {
  /// Number of resource identities accepted from [allocation].
  final int resourceCount;

  /// Width required to identify every resource.
  final int resourceWidth;

  /// Irrevocable framed input accepted by this owner.
  late final IrrevocableReadyValidInterface<LogicType> upstream;

  /// Irrevocable framed output driven by this owner.
  late final IrrevocableReadyValidInterface<LogicType> downstream;

  /// Irrevocable resource offer supplied by an external allocator.
  late final IrrevocableReadyValidInterface<Logic> allocation;

  /// Irrevocable resource release returned to the allocator.
  late final IrrevocableReadyValidInterface<TagRelease> release;

  /// Resource associated with the current downstream offer.
  Logic get resource => output('resource');

  /// High while a resource is retained, including while release is stalled.
  Logic get ownershipActive => output('ownershipActive');

  /// Pulses when a first beat and its offered resource are accepted together.
  Logic get acquireAccepted => output('acquireAccepted');

  /// Pulses when an accepted beat ends the framed transaction.
  Logic get finalAccepted => output('finalAccepted');

  /// Pulses when the retained resource release is accepted.
  Logic get releaseAccepted => output('releaseAccepted');

  /// Pulses when [cancel] converts active ownership into a release.
  Logic get cancelled => output('cancelled');

  /// High for valid non-first traffic presented without ownership.
  Logic get bodyWithoutOwnership => output('bodyWithoutOwnership');

  /// High for a valid first beat presented while another frame owns a resource.
  Logic get nestedFirst => output('nestedFirst');

  /// Module clock.
  @protected
  late final Logic clk;

  /// Module reset.
  @protected
  late final Logic reset;

  /// Synchronous cancellation request.
  @protected
  late final Logic cancel;

  /// Optional completion of an accepted final beat in a downstream pipeline.
  @protected
  late final Logic completion;

  /// Creates packet-scoped ownership around an external resource allocator.
  ReadyValidFramedResourceOwner({
    required Logic clk,
    required Logic reset,
    required IrrevocableReadyValidInterface<LogicType> upstream,
    required ReadyValidInterface<LogicType> downstream,
    required IrrevocableReadyValidInterface<Logic> allocation,
    required ReadyValidInterface<TagRelease> release,
    required this.resourceCount,
    required TransactionStartPredicate<LogicType> isFirst,
    required TransactionCompletionPredicate<LogicType> isFinal,
    Logic? cancel,
    Logic? completion,
    super.name = 'ready_valid_framed_resource_owner',
  })  : resourceWidth = max(1, resourceCount.log2Ceil),
        super(
          definitionName: 'ReadyValidFramedResourceOwner_R${resourceCount}_'
              '${upstream.data.name}_'
              '${cancel == null ? 'NoCancel' : 'Cancel'}_'
              '${completion == null ? 'Immediate' : 'Deferred'}_'
              '${payloadShapesIdentity([
                upstream.data,
                downstream.data,
                allocation.data,
                release.data
              ])}',
        ) {
    if (resourceCount < 1) {
      throw ArgumentError.value(
          resourceCount, 'resourceCount', 'Must be positive.');
    }
    if (allocation.data.width != resourceWidth ||
        release.data.tag.width != resourceWidth) {
      throw ArgumentError(
          'Allocation and release resource widths must be $resourceWidth.');
    }
    if (!rohdPayloadsCompatible([upstream.data, downstream.data],
        ignoreConstantNames: true)) {
      throw ArgumentError(
          'Framed input and output payloads must be compatible.');
    }
    downstream.requireConsumerComposableWith(ReadyValidContract.irrevocable,
        providerName: name);
    release.requireConsumerComposableWith(ReadyValidContract.irrevocable,
        providerName: name);

    this.clk = addInput('clk', clk);
    this.reset = addInput('reset', reset);
    this.cancel = cancel == null ? Const(0) : addInput('cancel', cancel);
    final deferredCompletion = completion != null;
    this.completion =
        completion == null ? Const(0) : addInput('completion', completion);
    this.upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<LogicType>(
          cloneInterfacePayload(downstream.data)),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    this.allocation = addPairInterface(
      allocation,
      PairRole.consumer,
      uniquify: (original) => 'allocation_$original',
    );
    this.release = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<TagRelease>(release.data.cloneTyped()),
      release,
      PairRole.provider,
      uniquify: (original) => 'release_$original',
    );
    addOutput('resource', width: resourceWidth);
    addOutput('ownershipActive');
    addOutput('acquireAccepted');
    addOutput('finalAccepted');
    addOutput('releaseAccepted');
    addOutput('cancelled');
    addOutput('bodyWithoutOwnership');
    addOutput('nestedFirst');

    final state = Logic(name: '${name}_state', width: 2);
    final retainedResource =
        Logic(name: '${name}_retained_resource', width: resourceWidth);
    final idle = state.eq(0).named('${name}_idle');
    final forwarding = state.eq(1).named('${name}_forwarding');
    final draining = state.eq(2).named('${name}_draining');
    final releasing = state.eq(3).named('${name}_releasing');
    final first = isFirst(this.upstream.data).named('${name}_first');
    final finalBeat = isFinal(this.upstream.data).named('${name}_final');
    if (first.width != 1 || finalBeat.width != 1) {
      throw ArgumentError('Framing predicates must return one-bit logic.');
    }

    final idleMayForward = (idle & first & this.allocation.valid)
        .named('${name}_idle_may_forward');
    final ownedMayForward =
        (forwarding & ~first).named('${name}_owned_may_forward');
    final mayForward = ((idleMayForward | ownedMayForward) & ~this.cancel)
        .named('${name}_may_forward');
    this.downstream.valid <= this.upstream.valid & mayForward;
    this.downstream.data <= this.upstream.data;
    this.upstream.ready <= this.downstream.ready & mayForward;
    this.allocation.ready <=
        idle &
            first &
            this.upstream.valid &
            this.downstream.ready &
            ~this.cancel;

    final transferAccepted =
        this.downstream.accepted.named('${name}_transfer_accepted');
    acquireAccepted <= this.allocation.accepted;
    finalAccepted <= transferAccepted & finalBeat;
    this.release.valid <= releasing;
    this.release.data.tag <= retainedResource;
    releaseAccepted <= this.release.accepted;
    cancelled <= this.cancel & (forwarding | draining);
    ownershipActive <= forwarding | draining | releasing;
    resource <= mux(idle, this.allocation.data, retainedResource);
    bodyWithoutOwnership <= this.upstream.valid & idle & ~first;
    nestedFirst <= this.upstream.valid & forwarding & first;

    Sequential(this.clk, reset: this.reset, resetValues: {
      state: 0,
      retainedResource: 0,
    }, [
      If(this.cancel & (forwarding | draining), then: [
        state < 3,
      ], orElse: [
        If(idle & transferAccepted, then: [
          retainedResource < this.allocation.data,
          state <
              mux(
                finalBeat,
                deferredCompletion
                    ? mux(
                        this.completion,
                        Logic.from(Const(3, width: 2)),
                        Logic.from(Const(2, width: 2)),
                      )
                    : Logic.from(Const(3, width: 2)),
                Logic.from(Const(1, width: 2)),
              ),
        ]),
        If(forwarding & transferAccepted & finalBeat, then: [
          state <
              (deferredCompletion
                  ? mux(
                      this.completion,
                      Logic.from(Const(3, width: 2)),
                      Logic.from(Const(2, width: 2)),
                    )
                  : Const(3, width: 2)),
        ]),
        If(draining & this.completion, then: [
          state < 3,
        ]),
      ]),
      If(releasing & this.release.accepted, then: [
        state < 0,
      ]),
    ]);
  }
}
