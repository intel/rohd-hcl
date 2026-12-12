// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// virtual_channel_recovery_input.dart
// Packet boundaries and buffered abort resolution at a link receiver.
//
// 2026 December 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Shared action boundary for a router input or terminal participant.
///
/// A set bit in `finishReady` must stay high, with its `finishAborted`
/// outcome unchanged, until the corresponding `completionTaken` bit pulses.
/// For an abort the receiver additionally waits for the in-band fence.
class VirtualChannelRecoveryInput<Flit extends Logic> extends Module {
  /// Offered resolution or packet completion.
  late final VirtualChannelCompletion reply;

  /// A return event can be taken.
  Logic get replyValid => output('replyValid');

  /// An abort request can be taken.
  Logic get abortReady => output('abortReady');

  /// The forward beat can be taken.
  Logic get inputReady => output('inputReady');

  /// The forward beat is an eligible data flit, not a fence.
  Logic get dataValid => output('dataValid');

  /// VCs in abort recovery.
  Logic get aborting => output('aborting');

  /// VCs whose abort fence has arrived.
  Logic get fenced => output('fenced');

  /// VCs whose packet completion transferred, excluding resolutions.
  Logic get completionTaken => output('completionTaken');

  /// An offered forward beat names an invalid VC.
  Logic get invalidInputVc => output('invalidInputVc');

  /// An offered request names an invalid VC.
  Logic get invalidAbortVc => output('invalidAbortVc');

  /// An unexpected fence or invalid open-packet framing.
  Logic get invalidFraming => output('invalidFraming');

  /// Creates the receiver state for one physical link.
  VirtualChannelRecoveryInput({
    required Logic clk,
    required Logic reset,
    required Logic inputValid,
    required PoolRequest<VirtualChannelLinkBeat<Flit>> inputBeat,
    required Logic takeData,
    required Logic abortValid,
    required VirtualChannelAbortRequest abortRequest,
    required Logic takeReply,
    required Logic finishReady,
    required Logic finishAborted,
    required TransactionStartPredicate<Flit> isFirst,
    required TransactionCompletionPredicate<Flit> isFinal,
    required super.name,
  }) : super(
          definitionName: 'VirtualChannelRecoveryInput_'
              '${inputBeat.poolCount}_'
              '${payloadShapesIdentity([inputBeat, abortRequest])}',
        ) {
    final vcCount = inputBeat.poolCount;
    if (abortRequest.vcCount != vcCount) {
      throw ArgumentError('The abort request must use the input VC count.');
    }
    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);
    final valid = addInput('inputValid', inputValid);
    final beat = addTypedInput('inputBeat', inputBeat);
    final dataReady = addInput('takeData', takeData);
    final requestValid = addInput('abortValid', abortValid);
    final request = addTypedInput('abortRequest', abortRequest);
    final replyReady = addInput('takeReply', takeReply);
    final finish = addInput('finishReady', finishReady, width: vcCount);
    final outcome = addInput('finishAborted', finishAborted, width: vcCount);
    addOutput('replyValid');
    addOutput('abortReady');
    addOutput('inputReady');
    addOutput('dataValid');
    addOutput('aborting', width: vcCount);
    addOutput('fenced', width: vcCount);
    addOutput('completionTaken', width: vcCount);
    addOutput('invalidInputVc');
    addOutput('invalidAbortVc');
    addOutput('invalidFraming');
    reply = addTypedPayloadOutput(
        this, 'reply', VirtualChannelCompletion(vcCount: vcCount));

    List<Logic> stateBits(String field) => [
          for (var vc = 0; vc < vcCount; vc++)
            Logic(name: '${name}_${field}_$vc'),
        ];
    final started = stateBits('started');
    final tailSeen = stateBits('tail');
    final recovering = stateBits('recovering');
    final fenceSeen = stateBits('fenced');
    final generations = stateBits('generation');
    aborting <= recovering.rconcat();
    fenced <= fenceSeen.rconcat();

    final first = isFirst(beat.data.data);
    final last = isFinal(beat.data.data);
    if (first.width != 1 || last.width != 1) {
      throw ArgumentError('Packet boundary predicates must return one bit.');
    }
    final fence = beat.data.isFence;
    final inputMatch = [
      for (var vc = 0; vc < vcCount; vc++) beat.pool.eq(vc),
    ];
    final abortMatch = [
      for (var vc = 0; vc < vcCount; vc++) request.vc.eq(vc),
    ];
    final dataAllowed = [
      for (var vc = 0; vc < vcCount; vc++)
        inputMatch[vc] & ~tailSeen[vc] & ~fenceSeen[vc] & (started[vc] ^ first),
    ].rconcat().or();
    final fenceAllowed = [
      for (var vc = 0; vc < vcCount; vc++)
        inputMatch[vc] & recovering[vc] & ~fenceSeen[vc],
    ].rconcat().or();
    final inRange = inputMatch.rconcat().or();
    final abortInRange = abortMatch.rconcat().or();
    dataValid <= valid & ~fence & dataAllowed & ~rst;
    inputReady <= mux(fence, fenceAllowed, dataAllowed & dataReady) & ~rst;
    invalidInputVc <= valid & ~inRange & ~rst;
    invalidAbortVc <= requestValid & ~abortInRange & ~rst;
    // A replacement may wait at the boundary once the old frame is closed.
    final dataOpen = [
      for (var vc = 0; vc < vcCount; vc++)
        inputMatch[vc] & ~tailSeen[vc] & ~fenceSeen[vc],
    ].rconcat().or();
    invalidFraming <=
        valid &
            inRange &
            ~rst &
            mux(fence, ~fenceAllowed, dataOpen & ~dataAllowed);
    final dataTaken = dataValid & dataReady;
    final fenceTaken = valid & inputReady & fence;

    final resolution = VirtualChannelCompletion(vcCount: vcCount);
    final resolutionPending = Logic(name: '${name}_resolution_pending');
    final held = Logic(name: '${name}_completion_held');
    final heldVc = Logic(name: '${name}_held_vc', width: reply.vc.width);
    abortReady <= abortInRange & ~resolutionPending & ~rst;
    final resolved = requestValid & abortReady;
    final completionRequests = [
      for (var vc = 0; vc < vcCount; vc++)
        finish[vc] & mux(recovering[vc], fenceSeen[vc], tailSeen[vc]),
    ];
    final grants = [
      for (var vc = 0; vc < vcCount; vc++)
        abortMatch[vc] &
            request.generation.eq(generations[vc]) &
            ~recovering[vc] &
            ~completionRequests[vc],
    ];
    // Stale generations receive a negative resolution without touching state.
    final useResolution = resolutionPending & ~held;
    final takePacket = Logic(name: '${name}_take_packet');
    final selection = PolicyArbiter(
      [
        for (var vc = 0; vc < vcCount; vc++)
          mux(held, heldVc.eq(vc), completionRequests[vc]),
      ],
      clk: clock,
      reset: rst,
      policy: roundRobinArbitrationPolicy,
      advanceMode: ArbitrationAdvanceMode.onAccepted,
      accepted: takePacket,
      name: '${name}_completion_arbiter',
    ).grants;
    final packet = VirtualChannelCompletion(vcCount: vcCount);
    Logic vcIndex = Const(0, width: reply.vc.width);
    for (var vc = 0; vc < vcCount; vc++) {
      vcIndex = mux(selection[vc], Const(vc, width: reply.vc.width), vcIndex);
    }
    packet.vc <= vcIndex;
    packet.generation <=
        [
          for (var vc = 0; vc < vcCount; vc++) selection[vc] & generations[vc],
        ].rconcat().or();
    packet.aborted <=
        [
          for (var vc = 0; vc < vcCount; vc++)
            selection[vc] & recovering[vc] & outcome[vc],
        ].rconcat().or();
    packet.isAbortResolution <= Const(0);
    final packetValid = selection.rconcat().or();
    replyValid <= (useResolution | packetValid) & ~rst;
    reply <= mux(useResolution, resolution, packet);
    takePacket <= replyValid & replyReady & ~useResolution;
    final finished = [
      for (var vc = 0; vc < vcCount; vc++) takePacket & selection[vc],
    ];
    completionTaken <= finished.rconcat();

    Sequential(clock, reset: rst, resetValues: {
      resolution: 0,
      resolutionPending: 0,
      held: 0,
      heldVc: 0,
      for (final bit in [
        ...started,
        ...tailSeen,
        ...recovering,
        ...fenceSeen,
        ...generations
      ])
        bit: 0,
    }, [
      If(resolved, then: [
        resolution.vc < request.vc,
        resolution.generation < request.generation,
        resolution.aborted < grants.rconcat().or(),
        resolution.isAbortResolution < 1,
        resolutionPending < 1,
      ], orElse: [
        If(useResolution & replyReady, then: [resolutionPending < 0]),
      ]),
      If(packetValid & ~useResolution & ~replyReady, then: [
        held < 1,
        heldVc < packet.vc,
      ], orElse: [
        If(takePacket, then: [held < 0]),
      ]),
      for (var vc = 0; vc < vcCount; vc++) ...[
        If(dataTaken & inputMatch[vc], then: [
          started[vc] < 1,
          tailSeen[vc] < last,
        ]),
        If(resolved & grants[vc], then: [recovering[vc] < 1]),
        If(fenceTaken & inputMatch[vc], then: [fenceSeen[vc] < 1]),
        If(finished[vc], then: [
          started[vc] < 0,
          tailSeen[vc] < 0,
          recovering[vc] < 0,
          fenceSeen[vc] < 0,
          generations[vc] < ~generations[vc],
        ]),
      ],
    ]);
  }
}
