// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// virtual_channel_recovery_payloads.dart
// Typed virtual-channel data, fence, and recovery-control payloads.
//
// 2026 December 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Caller-owned channels for one same-clock recoverable virtual-channel link.
///
/// The forward channel carries ordered flits and fences, `abortRequests` go
/// in the same direction, and `completions` return to the sender. Control
/// channels can be buffered independently without sharing data-slot credits.
/// {@category Interconnect}
typedef VirtualChannelRecoveryLink<Flit extends Logic> = ({
  IrrevocableReadyValidInterface<
      PoolRequest<VirtualChannelLinkBeat<Flit>>> forward,
  IrrevocableReadyValidInterface<VirtualChannelAbortRequest> abortRequests,
  IrrevocableReadyValidInterface<VirtualChannelCompletion> completions,
});

/// A flit or an ordered end-of-abort fence on a virtual-channel link.
///
/// Carry this payload in a `PoolRequest` to identify its virtual channel.
/// When [isFence] is zero, [data] is a flit. When [isFence] is one, [data]
/// is ignored and the transfer marks the end of the aborted packet. A fence
/// must not consume a receiver data-slot credit.
///
/// {@category Interconnect}
class VirtualChannelLinkBeat<LogicType extends Logic> extends LogicStructure
    implements PayloadShapeMetadata {
  @override
  String get payloadShapeMetadata => 'rohd_hcl.virtual_channel_link_beat.v1';

  /// Flit payload, meaningful only when [isFence] is zero.
  LogicType get data => elements[0] as LogicType;

  /// High for an ordered end-of-abort fence instead of a flit.
  Logic get isFence => elements[1];

  /// Creates a typed virtual-channel link beat.
  VirtualChannelLinkBeat(LogicType data, {String? name})
      : super([data, Logic(name: 'isFence')],
            name: name ?? '${data.name}_vc_link_beat');

  VirtualChannelLinkBeat._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  VirtualChannelLinkBeat<LogicType> clone({String? name}) =>
      VirtualChannelLinkBeat<LogicType>._clone(this, name: name);
}

/// A request to abort the current packet on one input virtual channel.
///
/// A request names the packet by [vc] and [generation]. After a positive
/// resolution, the requester must send an ordered fence on the forward link.
/// The channel identifies the physical input; consumers must reject [vc]
/// values outside [vcCount].
/// {@category Interconnect}
class VirtualChannelAbortRequest extends LogicStructure
    implements PayloadShapeMetadata {
  /// Number of virtual channels addressable by [vc].
  final int vcCount;

  @override
  String get payloadShapeMetadata =>
      'rohd_hcl.virtual_channel_abort_request.v2.$vcCount';

  /// Input virtual channel whose current packet is to be aborted.
  Logic get vc => elements[0];

  /// Link-local packet generation, alternating from zero after reset.
  Logic get generation => elements[1];

  /// Creates an abort request for one of [vcCount] virtual channels.
  VirtualChannelAbortRequest({required this.vcCount, String? name})
      : super([
          Logic(name: 'vc', width: max(1, vcCount.log2Ceil)),
          Logic(name: 'generation'),
        ], name: name ?? 'virtual_channel_abort_request') {
    if (vcCount < 1) {
      throw ArgumentError.value(vcCount, 'vcCount', 'Must be positive.');
    }
  }

  VirtualChannelAbortRequest._clone(LogicStructure original, this.vcCount,
      {String? name})
      : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  VirtualChannelAbortRequest clone({String? name}) =>
      VirtualChannelAbortRequest._clone(this, vcCount, name: name);
}

/// A packet completion or abort-request resolution for one link.
///
/// With [isAbortResolution] low, [aborted] distinguishes completed recovery
/// from normal completion. With [isAbortResolution] high, [aborted] grants
/// the matching abort request and authorizes its fence; zero rejects it
/// without requiring a fence. A grant is not a packet completion.
///
/// The sender must consume the completion and any outstanding request's
/// resolution before reusing the VC or changing its [generation].
/// {@category Interconnect}
class VirtualChannelCompletion extends LogicStructure
    implements PayloadShapeMetadata {
  /// Number of virtual channels addressable by [vc].
  final int vcCount;

  @override
  String get payloadShapeMetadata =>
      'rohd_hcl.virtual_channel_completion.v2.$vcCount';

  /// Virtual channel whose packet completed.
  Logic get vc => elements[0];

  /// Abort outcome for a completion, or permission to fence for a resolution.
  Logic get aborted => elements[1];

  /// Generation of the completed packet or the resolved request.
  Logic get generation => elements[2];

  /// High for an abort-request resolution, low for a packet completion.
  Logic get isAbortResolution => elements[3];

  /// Creates a typed return event for one of [vcCount] virtual channels.
  VirtualChannelCompletion({required this.vcCount, String? name})
      : super([
          Logic(name: 'vc', width: max(1, vcCount.log2Ceil)),
          Logic(name: 'aborted'),
          Logic(name: 'generation'),
          Logic(name: 'isAbortResolution'),
        ], name: name ?? 'virtual_channel_completion') {
    if (vcCount < 1) {
      throw ArgumentError.value(vcCount, 'vcCount', 'Must be positive.');
    }
  }

  VirtualChannelCompletion._clone(LogicStructure original, this.vcCount,
      {String? name})
      : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  VirtualChannelCompletion clone({String? name}) =>
      VirtualChannelCompletion._clone(this, vcCount, name: name);
}
