// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// virtual_channel_recovery_endpoint_core.dart
// Scheduled terminal packet completion and abort recovery.
//
// 2026 December 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interconnect/network_on_chip/routers/virtual_channel_recovery_input.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Terminal virtual-channel recovery with parent-scheduled transfers.
///
/// The parent must retain a stalled input offer. Non-aborted flits are offered
/// using [dataValid] and accepted with `takeData`. Aborted flits are discarded
/// through the ordered fence, after any already offered flit transfers.
/// Accepted flits pulse [inputVcReleased]; fences do not release data slots.
///
/// The return event [completion] remains stable until `takeCompletion`. A late
/// abort receives a negative resolution without changing a normal completion.
/// Packet effects already accepted at the terminal consumer cannot be undone.
/// {@category Interconnect}
class VirtualChannelRecoveryEndpointCore<LogicType extends Logic>
    extends Module {
  /// Input virtual-channel count.
  final int vcCount;

  /// Input beat can be accepted on this edge.
  Logic get inputReady => output('inputReady');

  /// A normal flit is offered to the terminal consumer.
  Logic get dataValid => output('dataValid');

  /// The offered abort request can be accepted on this edge.
  Logic get abortReady => output('abortReady');

  /// A completion or abort resolution is offered.
  Logic get completionValid => output('completionValid');

  /// Selected return event.
  late final VirtualChannelCompletion completion;

  /// One bit per VC with an accepted flit releasing a slot.
  Logic get inputVcReleased => output('inputVcReleased');

  /// One bit per VC in abort recovery.
  Logic get abortingVcs => output('abortingVcs');

  /// VCs fenced and awaiting the configured terminal cleanup acknowledgement.
  Logic get cleanupPendingVcs => output('cleanupPendingVcs');

  /// High when a valid input names an invalid VC.
  Logic get invalidInputVc => output('invalidInputVc');

  /// High when a valid abort request names an invalid VC.
  Logic get invalidAbortVc => output('invalidAbortVc');

  /// High for an unexpected fence or invalid open-packet framing.
  Logic get invalidFraming => output('invalidFraming');

  /// Creates a protocol-neutral endpoint recovery core.
  ///
  /// When supplied, `abortCleanupDone` acknowledges each pending cleanup.
  /// Otherwise the core has no consumer state to wait for after the fence.
  VirtualChannelRecoveryEndpointCore({
    required Logic clk,
    required Logic reset,
    required Logic inputValid,
    required PoolRequest<VirtualChannelLinkBeat<LogicType>> inputBeat,
    required Logic takeData,
    required Logic abortValid,
    required VirtualChannelAbortRequest abortRequest,
    required Logic takeCompletion,
    required TransactionStartPredicate<LogicType> isFirst,
    required TransactionCompletionPredicate<LogicType> isFinal,
    Logic? abortCleanupDone,
    String name = 'virtual_channel_recovery_endpoint_core',
  })  : vcCount = inputBeat.poolCount,
        super(
          name: name,
          definitionName: 'VirtualChannelRecoveryEndpointCore_'
              'V${inputBeat.poolCount}_'
              '${abortCleanupDone == null ? 'Immediate' : 'Cleanup'}_'
              '${payloadShapesIdentity([inputBeat, abortRequest])}',
        ) {
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localInputValid = addInput('inputValid', inputValid);
    final localBeat = addTypedInput('inputBeat', inputBeat);
    final localTakeData = addInput('takeData', takeData);
    final localAbortValid = addInput('abortValid', abortValid);
    final localAbort = addTypedInput('abortRequest', abortRequest);
    final localTakeCompletion = addInput('takeCompletion', takeCompletion);
    addOutput('inputReady');
    addOutput('dataValid');
    addOutput('abortReady');
    addOutput('completionValid');
    addOutput('inputVcReleased', width: vcCount);
    addOutput('abortingVcs', width: vcCount);
    addOutput('cleanupPendingVcs', width: vcCount);
    addOutput('invalidInputVc');
    addOutput('invalidAbortVc');
    addOutput('invalidFraming');
    final retireData = Logic(name: '${name}_retire_data');
    final finishReady = Logic(name: '${name}_finish_ready', width: vcCount);
    final allVcs = Const(LogicValue.filled(vcCount, LogicValue.one));
    final input = VirtualChannelRecoveryInput<LogicType>(
      clk: localClk,
      reset: localReset,
      inputValid: localInputValid,
      inputBeat: localBeat,
      takeData: retireData,
      abortValid: localAbortValid,
      abortRequest: localAbort,
      takeReply: localTakeCompletion,
      finishReady: finishReady,
      finishAborted: allVcs,
      isFirst: isFirst,
      isFinal: isFinal,
      name: '${name}_input',
    );
    completion = addTypedPayloadOutput(this, 'completion', input.reply);
    completion <= input.reply;
    completionValid <= input.replyValid;
    inputReady <= input.inputReady;
    abortReady <= input.abortReady;
    abortingVcs <= input.aborting;
    invalidInputVc <= input.invalidInputVc;
    invalidAbortVc <= input.invalidAbortVc;
    invalidFraming <= input.invalidFraming;
    if (abortCleanupDone == null) {
      finishReady <= allVcs;
      cleanupPendingVcs <= Const(0, width: vcCount);
    } else {
      final cleanup =
          addInput('abortCleanupDone', abortCleanupDone, width: vcCount);
      final cleaned = Logic(name: '${name}_cleaned', width: vcCount);
      cleanupPendingVcs <= input.fenced & ~cleaned;
      finishReady <= ~input.aborting | cleaned;
      Sequential(localClk, reset: localReset, resetValues: {
        cleaned: 0
      }, [
        cleaned <
            ((cleaned | (cleanup & input.fenced)) & ~input.completionTaken),
      ]);
    }

    final heldOffer = Logic(name: '${name}_held_offer');
    final inputMatches = [
      for (var vc = 0; vc < vcCount; vc++) localBeat.pool.eq(vc),
    ];
    final discard = (inputMatches.rconcat() & input.aborting).or() & ~heldOffer;
    dataValid <= input.dataValid & ~discard;
    retireData <= discard | localTakeData;
    inputVcReleased <=
        [
          for (var vc = 0; vc < vcCount; vc++)
            input.dataValid & retireData & inputMatches[vc],
        ].rconcat();
    Sequential(localClk, reset: localReset, resetValues: {
      heldOffer: 0
    }, [
      heldOffer < (dataValid & ~localTakeData),
    ]);
  }
}
