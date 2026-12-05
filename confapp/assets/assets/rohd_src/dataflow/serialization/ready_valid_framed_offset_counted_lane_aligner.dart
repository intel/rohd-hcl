// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_framed_offset_counted_lane_aligner.dart
// Ready/valid shell for scheduled framed lane alignment.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/serialization/scheduled_framed_lane_aligner.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/lane_payloads.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/ready_valid_frame.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/utils.dart';

/// Aligns a framed counted-lane stream into framed masked output lanes.
///
/// [ScheduledFramedLaneAligner] owns rotation, buffering, frame boundaries,
/// output offsets, and retained presentation. This shell maps accepted
/// ready/valid transfers to its write and advance actions.
///
/// Input and output offsets outside the lane count are treated as zero. Each
/// input must have a nonzero valid count no larger than the lane count.
/// Invalid accepted beats are discarded and reported by [invalidInputCount].
/// {@category Dataflow}
class ReadyValidFramedOffsetCountedLaneAligner<LogicType extends Logic>
    extends Module {
  /// Number of lanes in each input and output beat.
  final int laneCount;

  /// Number of complete input beats retained by the internal buffer.
  final int bufferBeats;

  late final ReadyValidInterface<Frame<CompactedLanes<LogicType>>> _upstream;
  late final IrrevocableReadyValidInterface<Frame<MaskedLanes<LogicType>>>
      _downstream;

  /// Framed dense counted input lanes.
  ReadyValidInterface<Frame<CompactedLanes<LogicType>>> get upstream =>
      _upstream;

  /// Framed sparse masked output lanes.
  IrrevocableReadyValidInterface<Frame<MaskedLanes<LogicType>>>
      get downstream => _downstream;

  /// Number of stream lanes waiting to be presented or consumed.
  Logic get bufferedCount => output('bufferedCount');

  /// High when an accepted input has an invalid valid-lane count.
  Logic get invalidInputCount => output('invalidInputCount');

  /// Creates a framed offset-aware counted-lane aligner.
  ReadyValidFramedOffsetCountedLaneAligner({
    required Logic clk,
    required Logic reset,
    required Logic start,
    required Logic inputOffset,
    required Logic outputOffset,
    required Logic advanceCount,
    required ReadyValidInterface<Frame<CompactedLanes<LogicType>>> upstream,
    required ReadyValidInterface<Frame<MaskedLanes<LogicType>>> downstream,
    this.bufferBeats = 2,
    String name = 'ready_valid_framed_offset_counted_lane_aligner',
  })  : laneCount = upstream.data.data.laneCount,
        super(
          definitionName: 'ReadyValidFramedOffsetCountedLaneAligner_L'
              '${upstream.data.data.laneCount}_B$bufferBeats'
              '_W${upstream.data.data.lanes.elementWidth}_'
              'I${inputOffset.width}_O${outputOffset.width}_'
              'A${advanceCount.width}_'
              '${payloadShapesIdentity([upstream.data, downstream.data])}',
          name: name,
        ) {
    if (bufferBeats < 2) {
      throw ArgumentError.value(
        bufferBeats,
        'bufferBeats',
        'Must retain at least two beats.',
      );
    }
    if (downstream.data.data.laneCount != laneCount ||
        downstream.data.data.lanes.elementWidth !=
            upstream.data.data.lanes.elementWidth) {
      throw ArgumentError('Input and output lane shapes must match.');
    }
    final inputs = upstream.data.data.lanes.arrayElements;
    if (!rohdPayloadsCompatible(inputs, ignoreConstantNames: true) ||
        inputs.any((input) => downstream.data.data.lanes.arrayElements.any(
            (output) => !rohdPayloadsCompatible([input, output],
                ignoreConstantNames: true)))) {
      throw ArgumentError('Routed lane payloads must be compatible.');
    }

    upstream.requireProviderComposableWith(
      ReadyValidContract.readyAndValid,
      consumerName: name,
    );
    downstream.requireConsumerComposableWith(
      ReadyValidContract.irrevocable,
      providerName: name,
    );

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localStart = addInput('start', start);
    final localInputOffset = addInput(
      'inputOffset',
      inputOffset,
      width: inputOffset.width,
    );
    final localOutputOffset = addInput(
      'outputOffset',
      outputOffset,
      width: outputOffset.width,
    );
    final localAdvanceCount = addInput(
      'advanceCount',
      advanceCount,
      width: advanceCount.width,
    );
    _upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    _downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<Frame<MaskedLanes<LogicType>>>(
        downstream.data.cloneTyped(),
      ),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    addOutput(
      'bufferedCount',
      width: widthFor((laneCount * bufferBeats) + 1),
    );
    addOutput('invalidInputCount');

    final write = Logic(name: '${name}_write');
    final advance = Logic(name: '${name}_advance');
    final input = cloneTypedPayload(_upstream.data, name: '${name}_input');
    final core = ScheduledFramedLaneAligner<LogicType>(
      clk: localClk,
      reset: localReset,
      inputFrame: input,
      start: localStart,
      write: write,
      advance: advance,
      inputOffset: localInputOffset,
      outputOffset: localOutputOffset,
      advanceCount: localAdvanceCount,
      bufferBeats: bufferBeats,
      name: '${name}_core',
    );

    ReadyValidIngressAttachmentPolicy<Frame<CompactedLanes<LogicType>>>(
      supportsSameCycleReplacement: false,
    ).attach(
      upstream: _upstream,
      canAccept: core.canWrite,
      accept: write,
      payload: input,
    );
    final offer = cloneTypedPayload(_downstream.data, name: '${name}_offer');
    for (var lane = 0; lane < laneCount; lane++) {
      offer.data.lanes.arrayElements[lane] <=
          core.alignedFrame.data.lanes.arrayElements[lane];
    }
    offer.data.validMask <= core.alignedFrame.data.validMask;
    offer.last <= core.alignedFrame.last;
    ReadyValidEgressAttachmentPolicy<Frame<MaskedLanes<LogicType>>>().attach(
      downstream: _downstream,
      offerValid: core.presenting,
      payload: offer,
      transfer: advance,
    );
    bufferedCount <= core.bufferedCount;
    invalidInputCount <= core.invalidInputCount;
  }
}
