// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_counted_lane_window.dart
// Ready/valid shell for scheduled counted-lane buffering.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/serialization/scheduled_counted_lane_window.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/lane_payloads.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/utils.dart';

/// Retains dense counted lanes behind a ready/valid transport.
///
/// [ScheduledCountedLaneWindow] owns queueing, count validation, and variable
/// advancement. This shell maps accepted transfers to its explicit write and
/// advance actions. The output remains stable while stalled. A full presented
/// window may accept appends because they only change buffered tail lanes; a
/// partial presented window backpressures writes until it is accepted.
///
/// This block intentionally has no frame marker. Compose it inside a
/// frame-aware path when variable advancement must preserve packet boundaries.
/// {@category Dataflow}
class ReadyValidCountedLaneWindow<LogicType extends Logic> extends Module {
  /// Number of lanes in each input and output beat.
  final int laneCount;

  /// Number of complete beats that fit in the sliding buffer.
  final int bufferBeats;

  late final ReadyValidInterface<CompactedLanes<LogicType>> _upstream;
  late final IrrevocableReadyValidInterface<CompactedLanes<LogicType>>
      _downstream;

  /// Dense counted input lanes.
  ReadyValidInterface<CompactedLanes<LogicType>> get upstream => _upstream;

  /// Dense counted output window.
  IrrevocableReadyValidInterface<CompactedLanes<LogicType>> get downstream =>
      _downstream;

  /// Number of buffered lanes, including lanes currently offered downstream.
  Logic get bufferedCount => output('bufferedCount');

  /// High when an accepted input has zero or too many valid lanes.
  Logic get invalidInputCount => output('invalidInputCount');

  /// High when an accepted output requests zero or too many lanes to advance.
  Logic get invalidAdvance => output('invalidAdvance');

  /// Creates a counted-lane sliding window.
  ReadyValidCountedLaneWindow({
    required Logic clk,
    required Logic reset,
    required Logic advanceCount,
    required ReadyValidInterface<CompactedLanes<LogicType>> upstream,
    required ReadyValidInterface<CompactedLanes<LogicType>> downstream,
    this.bufferBeats = 2,
    String name = 'ready_valid_counted_lane_window',
  })  : laneCount = upstream.data.laneCount,
        super(
          definitionName: 'ReadyValidCountedLaneWindow_L'
              '${upstream.data.laneCount}_B$bufferBeats'
              '_W${upstream.data.lanes.elementWidth}_A${advanceCount.width}_'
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
    if (downstream.data.laneCount != laneCount ||
        downstream.data.lanes.elementWidth !=
            upstream.data.lanes.elementWidth ||
        downstream.data.countWidth != upstream.data.countWidth) {
      throw ArgumentError('Input and output counted-lane shapes must match.');
    }
    final inputs = upstream.data.lanes.arrayElements;
    if (!rohdPayloadsCompatible(inputs, ignoreConstantNames: true) ||
        inputs.any((input) => downstream.data.lanes.arrayElements.any(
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
      IrrevocableReadyValidInterface<CompactedLanes<LogicType>>(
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
    addOutput('invalidAdvance');

    final write = Logic(name: '${name}_write');
    final advance = Logic(name: '${name}_advance');
    final input = cloneTypedPayload(_upstream.data, name: '${name}_input');
    final core = ScheduledCountedLaneWindow<LogicType>(
      clk: localClk,
      reset: localReset,
      inputLanes: input,
      load: Const(0),
      write: write,
      advance: advance,
      advanceCount: localAdvanceCount,
      clear: Const(0),
      bufferBeats: bufferBeats,
      name: '${name}_core',
    );
    final appendPreservesPresentation = core.bufferedCount.gte(laneCount).named(
          '${name}_append_preserves_presentation',
        );

    ReadyValidIngressAttachmentPolicy<CompactedLanes<LogicType>>(
      supportsSameCycleReplacement: false,
    ).attach(
      upstream: _upstream,
      canAccept: core.canWrite &
          (core.bufferedCount.eq(0) |
              _downstream.ready |
              appendPreservesPresentation),
      accept: write,
      payload: input,
    );

    final offer = cloneTypedPayload(_downstream.data, name: '${name}_offer');
    for (var lane = 0; lane < laneCount; lane++) {
      offer.lanes.arrayElements[lane] <= core.window.lanes.arrayElements[lane];
    }
    offer.validCount <= core.window.validCount;
    offer.consumedMask <= core.window.consumedMask;
    ReadyValidEgressAttachmentPolicy<CompactedLanes<LogicType>>().attach(
      downstream: _downstream,
      offerValid: core.bufferedCount.neq(0),
      payload: offer,
      transfer: advance,
    );
    bufferedCount <= core.bufferedCount;
    invalidInputCount <= core.invalidInputCount;
    invalidAdvance <= core.invalidAdvance;
  }
}
