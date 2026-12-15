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
/// beat, except that an already stalled downstream beat must transfer first.
/// A cancellation received during that stall is retained even if it is pulsed.
///
/// When [completion] is supplied, accepting a final beat stops further
/// forwarding but retains ownership until [completion] is asserted. This lets a
/// downstream pipeline accept a tail before the tail reaches its externally
/// visible completion point. Omitting [completion] preserves immediate release
/// after final-beat acceptance.
///
/// The component does not interpret route, packet, VC, or credit metadata.
/// Callers supply the framing predicates and the resource allocator.
///
/// This is a ready/valid shell around [FramedResourceOwner].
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
              '${cancel == null ? 'NoCancel' : 'Cancel'}_'
              '${completion == null ? 'Immediate' : 'Deferred'}_'
              'W${upstream.data.width}',
        ) {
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

    final beatValid = Logic(name: 'beat_valid');
    final beat = this.upstream.data.cloneTyped(name: 'beat');
    final allocate = Logic(name: 'allocate');
    final allocatedResource =
        this.allocation.data.cloneTyped(name: 'allocated_resource');
    final transfer = Logic(name: 'transfer');
    final takeRelease = Logic(name: 'take_release');
    var coreCancel = this.cancel;
    if (cancel != null) {
      final held = Logic(name: 'held_offer');
      final pendingCancel = Logic(name: 'pending_cancel');
      coreCancel = ((this.cancel | pendingCancel) & ~held).named('core_cancel');
      Sequential(this.clk, reset: this.reset, resetValues: {
        held: 0,
        pendingCancel: 0,
      }, [
        If(this.downstream.stalled, then: [held < 1]),
        If(this.downstream.accepted, then: [held < 0]),
        If(held & this.cancel, then: [pendingCancel < 1]),
        If(coreCancel, then: [pendingCancel < 0]),
      ]);
    }
    final core = FramedResourceOwner<LogicType>(
      clk: this.clk,
      reset: this.reset,
      beatValid: beatValid,
      beat: beat,
      transfer: transfer,
      allocate: allocate,
      allocatedResource: allocatedResource,
      takeRelease: takeRelease,
      resourceCount: resourceCount,
      isFirst: isFirst,
      isFinal: isFinal,
      cancel: cancel == null ? null : coreCancel,
      completion: completion == null ? null : this.completion,
      name: 'core',
    );

    // A beat moves from upstream to downstream in one cycle, so the upstream
    // and allocation handshakes also wait for the downstream to be ready. The
    // core sees the raw beat and the raw allocation offer: it takes the
    // allocation only together with the first beat.
    ReadyValidIngressAttachmentPolicy<LogicType>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    ).attach(
      upstream: this.upstream,
      canAccept: this.downstream.ready & core.canTransfer,
      accept: beatValid,
      payload: beat,
    );
    ReadyValidIngressAttachmentPolicy<Logic>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    ).attach(
      upstream: this.allocation,
      canAccept: core.canAllocate & this.downstream.ready,
      accept: allocate,
      payload: allocatedResource,
    );
    // The downstream payload may be a packed or renamed bridge of the
    // upstream schema.
    final forwarded = this.downstream.data.cloneTyped(name: 'forwarded')
      ..gets(this.upstream.data);
    ReadyValidEgressAttachmentPolicy<LogicType>().attach(
      downstream: this.downstream,
      offerValid: core.transferValid,
      payload: forwarded,
      transfer: transfer,
    );
    final released = this.release.data.cloneTyped(name: 'released');
    released.tag <= core.releaseResource;
    ReadyValidEgressAttachmentPolicy<TagRelease>().attach(
      downstream: this.release,
      offerValid: core.releaseValid,
      payload: released,
      transfer: takeRelease,
    );

    for (final status in [
      core.resource,
      core.ownershipActive,
      core.acquireAccepted,
      core.finalAccepted,
      core.releaseAccepted,
      core.cancelled,
      core.bodyWithoutOwnership,
      core.nestedFirst,
    ]) {
      addOutput(status.name, width: status.width) <= status;
    }
  }
}
