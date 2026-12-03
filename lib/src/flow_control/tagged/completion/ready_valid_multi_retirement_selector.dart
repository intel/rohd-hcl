// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_multi_retirement_selector.dart
// Buffered contiguous-prefix retirement selection.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/lane_payloads.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/completion/multi_retirement_selector_core.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

String _multiRetirementDefinitionName<LogicType extends Logic>(
        CompactedLanes<Logic> headWindow,
        List<LogicType> completionData,
        CompactedLanes<Tagged<LogicType>> downstream,
        bool connectDownstream) =>
    'ReadyValidMultiRetirementSelector_L${headWindow.laneCount}_'
    'T${headWindow.lanes.elementWidth}_'
    'W${completionData.isEmpty ? 0 : completionData.first.width}_'
    '${connectDownstream ? 'Connected' : 'Internal'}_'
    '${payloadShapesIdentity([headWindow, ...completionData, downstream])}';

/// Ready/valid shell for [MultiRetirementSelector].
///
/// Selects and retains the largest oldest-ready retirement prefix.
/// `headWindow` supplies dense oldest-to-youngest order tags. Each aligned
/// `completionValid` and `completionData` entry describes completion state for
/// that order lane. `retirementAllowed` is a policy sideband that may stop the
/// prefix at an exception, serialization point, or other caller-defined
/// boundary.
///
/// A non-empty prefix is captured into one irrevocable [downstream] bundle.
/// Input state may change while that bundle is stalled without changing the
/// offer. Accepted output is not replaced on the same edge, leaving the caller
/// one cycle to apply order-window and completion-table release side effects.
/// Quiesce blocks new captures but does not revoke a retained output.
/// {@category Flow Control}
class ReadyValidMultiRetirementSelector<LogicType extends Logic>
    extends Module {
  /// Number of head and retirement lanes.
  final int laneCount;

  /// Width of order and completion tags.
  final int tagWidth;

  /// Irrevocable dense oldest-to-youngest retirement bundle.
  late final IrrevocableReadyValidInterface<CompactedLanes<Tagged<LogicType>>>
      downstream;

  /// Largest currently capturable prefix count.
  Logic get proposedCount => output('proposedCount');

  /// One bit per currently capturable prefix lane.
  Logic get proposedMask => output('proposedMask');

  /// High while an output bundle is retained.
  Logic get busy => output('busy');

  /// High when quiesce is requested and no output remains retained.
  Logic get quiesced => output('quiesced');

  /// Creates a buffered contiguous-prefix retirement selector.
  ///
  /// With [connectDownstream] false, the supplied interface is used only as a
  /// schema. The selector exposes a detached [downstream] observation with
  /// `ready` fixed low; a captured bundle remains held until reset. Use
  /// [MultiRetirementSelector] to drive retirement with an explicit action.
  ReadyValidMultiRetirementSelector(
      {required Logic clk,
      required Logic reset,
      required Logic quiesce,
      required CompactedLanes<Logic> headWindow,
      required Logic completionValid,
      required List<LogicType> completionData,
      required Logic retirementAllowed,
      required ReadyValidInterface<CompactedLanes<Tagged<LogicType>>>
          downstream,
      bool connectDownstream = true,
      super.name = 'ready_valid_multi_retirement_selector'})
      : laneCount = headWindow.laneCount,
        tagWidth = headWindow.lanes.elementWidth,
        super(
            definitionName: _multiRetirementDefinitionName(headWindow,
                completionData, downstream.data, connectDownstream)) {
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localQuiesce = addInput('quiesce', quiesce);
    final localHeadWindow = addTypedInput('headWindow', headWindow);
    final localCompletionValid = addInput('completionValid', completionValid,
        width: completionValid.width);
    final localCompletionData = [
      for (final (lane, completion) in completionData.indexed)
        addTypedInput('completionData$lane', completion)
    ];
    final localRetirementAllowed = addInput(
        'retirementAllowed', retirementAllowed,
        width: retirementAllowed.width);
    final offer =
        IrrevocableReadyValidInterface(cloneTypedPayload(downstream.data));
    if (connectDownstream) {
      downstream.requireConsumerComposableWith(ReadyValidContract.irrevocable,
          providerName: name);
      this.downstream = addPairInterfaceFrom(
        offer,
        downstream,
        PairRole.provider,
        uniquify: (original) => 'downstream_$original',
      );
    } else {
      this.downstream =
          IrrevocableReadyValidInterface(cloneTypedPayload(downstream.data))
            ..ready.gets(Const(0));
      offer.connectIO(this, this.downstream,
          outputTags: const [PairDirection.fromProvider],
          uniquify: (original) => 'downstream_$original');
      offer.ready <= this.downstream.ready;
    }
    final retire = Logic(name: '${name}_retire');
    final core = MultiRetirementSelector<LogicType>(
      clk: localClk,
      reset: localReset,
      quiesce: localQuiesce,
      headWindow: localHeadWindow,
      completionValid: localCompletionValid,
      completionData: localCompletionData,
      retirementAllowed: localRetirementAllowed,
      retirementSchema: offer.data,
      retire: retire,
      name: '${name}_core',
    );
    ReadyValidEgressAttachmentPolicy<CompactedLanes<Tagged<LogicType>>>(
      coreGatesTransfer: true,
    ).attach(
      downstream: offer,
      offerValid: core.retirementValid,
      payload: core.retirement,
      transfer: retire,
    );

    addOutput('proposedCount', width: core.proposedCount.width) <=
        core.proposedCount;
    addOutput('proposedMask', width: core.proposedMask.width) <=
        core.proposedMask;
    addOutput('busy') <= core.retirementValid;
    addOutput('quiesced') <= core.quiesced;
  }
}
