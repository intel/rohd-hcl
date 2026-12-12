// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_virtual_channel_recovery_endpoint.dart
// Terminal participant for virtual-channel packet recovery.
//
// 2026 December 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Terminates a virtual-channel link with packet completion and abort recovery.
///
/// The endpoint directly transfers ordinary flits to [downstream]. It accepts
/// and discards flits for an aborted VC until that VC's in-band fence arrives.
/// A flit already offered to a stalled downstream remains offered until it
/// transfers, even if an abort is accepted in the meantime.
///
/// Each VC admits one packet until its packet completion is accepted. A data
/// transfer frees a receiver slot and pulses [inputVcReleased], including a
/// discarded flit; a fence consumes and releases no data slot. The endpoint
/// cannot undo effects of flits already accepted by [downstream].
/// The forward input must retain a stalled offer. Abort requests and
/// return events are separate handshaken control channels. Send a fence only
/// after a positive resolution. A request delivered after normal completion
/// receives a negative resolution for its original generation.
/// {@category Interconnect}
class ReadyValidVirtualChannelRecoveryEndpoint<LogicType extends Logic>
    extends Module {
  /// Number of input virtual channels.
  final int vcCount;

  /// Forward link carrying pool-tagged flits and fences.
  late final IrrevocableReadyValidInterface<
      PoolRequest<VirtualChannelLinkBeat<LogicType>>> upstream;

  /// Flits delivered to the terminal consumer.
  late final IrrevocableReadyValidInterface<PoolRequest<LogicType>> downstream;

  /// Requests to abort one input VC.
  late final ReadyValidInterface<VirtualChannelAbortRequest> abortRequests;

  /// Packet completions and abort-request resolutions.
  late final IrrevocableReadyValidInterface<VirtualChannelCompletion>
      completion;

  /// One bit per input VC whose accepted flit released a slot on this edge.
  Logic get inputVcReleased => output('inputVcReleased');

  /// One bit per VC waiting for its abort fence or completion acknowledgement.
  Logic get abortingVcs => output('abortingVcs');

  /// VCs fenced and awaiting the configured terminal cleanup acknowledgement.
  Logic get cleanupPendingVcs => output('cleanupPendingVcs');

  /// High when a valid forward beat names an invalid VC.
  Logic get invalidInputVc => output('invalidInputVc');

  /// High when a valid abort request names an invalid VC.
  Logic get invalidAbortVc => output('invalidAbortVc');

  /// High for a data beat inconsistent with the current packet boundary.
  Logic get invalidFraming => output('invalidFraming');

  /// Creates a terminal participant for a typed virtual-channel link.
  ///
  /// Supply `abortCleanupDone` if the consumer retains partial packet state.
  /// It acknowledges each matching [cleanupPendingVcs] bit after discarding
  /// that VC's partial state; the endpoint then offers packet completion.
  ReadyValidVirtualChannelRecoveryEndpoint({
    required Logic clk,
    required Logic reset,
    required IrrevocableReadyValidInterface<
            PoolRequest<VirtualChannelLinkBeat<LogicType>>>
        upstream,
    required ReadyValidInterface<PoolRequest<LogicType>> downstream,
    required ReadyValidInterface<VirtualChannelAbortRequest> abortRequests,
    required ReadyValidInterface<VirtualChannelCompletion> completion,
    required TransactionStartPredicate<LogicType> isFirst,
    required TransactionCompletionPredicate<LogicType> isFinal,
    Logic? abortCleanupDone,
    String name = 'ready_valid_virtual_channel_recovery_endpoint',
  })  : vcCount = upstream.data.poolCount,
        super(
          name: name,
          definitionName: 'ReadyValidVirtualChannelRecoveryEndpoint_'
              'V${upstream.data.poolCount}_'
              '${abortCleanupDone == null ? 'Immediate' : 'Cleanup'}_'
              '${payloadShapesIdentity([
                upstream.data,
                downstream.data,
                abortRequests.data,
                completion.data,
              ])}',
        ) {
    if (downstream.data.poolCount != vcCount ||
        abortRequests.data.vcCount != vcCount ||
        completion.data.vcCount != vcCount) {
      throw ArgumentError(
          'Every endpoint boundary must use the same VC count.');
    }
    if (!rohdPayloadsCompatible([upstream.data.data.data, downstream.data.data],
        ignoreConstantNames: true)) {
      throw ArgumentError('Endpoint flit payload shapes are incompatible.');
    }
    downstream.requireConsumerComposableWith(ReadyValidContract.irrevocable,
        providerName: name);
    completion.requireConsumerComposableWith(ReadyValidContract.irrevocable,
        providerName: name);
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final cleanup = abortCleanupDone == null
        ? null
        : addInput('abortCleanupDone', abortCleanupDone, width: vcCount);
    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<PoolRequest<LogicType>>(
          downstream.data.cloneTyped()),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    this.abortRequests = addPairInterface(abortRequests, PairRole.consumer,
        uniquify: (original) => 'abort_$original');
    this.completion = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<VirtualChannelCompletion>(
          completion.data.cloneTyped()),
      completion,
      PairRole.provider,
      uniquify: (original) => 'completion_$original',
    );
    addOutput('inputVcReleased', width: vcCount);
    addOutput('abortingVcs', width: vcCount);
    addOutput('cleanupPendingVcs', width: vcCount);
    addOutput('invalidInputVc');
    addOutput('invalidAbortVc');
    addOutput('invalidFraming');

    final core = VirtualChannelRecoveryEndpointCore<LogicType>(
      clk: localClk,
      reset: localReset,
      inputValid: this.upstream.valid,
      inputBeat: this.upstream.data,
      takeData: this.downstream.ready,
      abortValid: this.abortRequests.valid,
      abortRequest: this.abortRequests.data,
      takeCompletion: this.completion.ready,
      isFirst: isFirst,
      isFinal: isFinal,
      abortCleanupDone: cleanup,
      name: '${name}_core',
    );
    this.upstream.ready <= core.inputReady;
    this.downstream.valid <= core.dataValid;
    this.downstream.data.pool <= this.upstream.data.pool;
    this.downstream.data.data <= this.upstream.data.data.data;
    this.abortRequests.ready <= core.abortReady;
    this.completion.valid <= core.completionValid;
    this.completion.data <= core.completion;
    inputVcReleased <= core.inputVcReleased;
    abortingVcs <= core.abortingVcs;
    cleanupPendingVcs <= core.cleanupPendingVcs;
    invalidInputVc <= core.invalidInputVc;
    invalidAbortVc <= core.invalidAbortVc;
    invalidFraming <= core.invalidFraming;
  }
}
