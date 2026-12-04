// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_lane_compactor.dart
// Ready/valid shells for stable lane compaction.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/layout/scheduled_lane_compactor.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/lane_payloads.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/ready_valid_frame.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

export 'lane_compactor.dart';
export 'scheduled_lane_compactor.dart';

String _laneCompactorDefinitionName<LogicType extends Logic>(
  ReadyValidInterface<MaskedLanes<LogicType>> upstream,
  ReadyValidInterface<CompactedLanes<LogicType>> downstream,
) =>
    'ReadyValidLaneCompactor_L${upstream.data.laneCount}_'
    '${upstream.data.lanes.elementWidth}_C${downstream.data.countWidth}_'
    '${payloadShapesIdentity([upstream.data, downstream.data])}';

void _validateLaneRouting<LogicType extends Logic>(
  MaskedLanes<LogicType> input,
  CompactedLanes<LogicType> output,
) {
  final inputs = input.lanes.arrayElements;
  if (input.laneCount != output.laneCount ||
      !rohdPayloadsCompatible(inputs, ignoreConstantNames: true) ||
      inputs.any((source) => output.lanes.arrayElements.any((destination) =>
          !rohdPayloadsCompatible([source, destination],
              ignoreConstantNames: true)))) {
    throw ArgumentError('Routed lane payloads must be compatible.');
  }
}

void _connectCompactedLanes<LogicType extends Logic>(
  CompactedLanes<LogicType> destination,
  CompactedLanes<LogicType> source,
) {
  destination.validCount <= source.validCount;
  destination.consumedMask <= source.consumedMask;
  for (var index = 0; index < destination.laneCount; index++) {
    destination.lanes.arrayElements[index] <= source.lanes.arrayElements[index];
  }
}

/// Compacts sparse typed lanes across a ready/valid transport.
///
/// [ScheduledLaneCompactor] owns the protocol-neutral compaction and
/// retention. This shell maps accepted input and output transfers to its
/// capture and release actions. The output remains stable while stalled, and
/// an accepted output may be replaced on the same clock edge.
/// {@category Dataflow}
class ReadyValidLaneCompactor<LogicType extends Logic> extends Module {
  /// Number of input and output lanes.
  final int laneCount;

  /// Sparse masked input.
  late final ReadyValidInterface<MaskedLanes<LogicType>> _upstream;

  /// Dense counted output.
  late final IrrevocableReadyValidInterface<CompactedLanes<LogicType>>
      _downstream;

  /// High while an output beat is retained.
  Logic get occupied => output('occupied');

  /// Creates a stable-order lane compactor.
  ReadyValidLaneCompactor({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<MaskedLanes<LogicType>> upstream,
    required ReadyValidInterface<CompactedLanes<LogicType>> downstream,
    super.name = 'ready_valid_lane_compactor',
  })  : laneCount = upstream.data.laneCount,
        super(
            definitionName:
                _laneCompactorDefinitionName(upstream, downstream)) {
    _validateLaneRouting(upstream.data, downstream.data);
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
    addOutput('occupied');

    final capture = Logic(name: '${name}_capture');
    final release = Logic(name: '${name}_release');
    final input = cloneTypedPayload(_upstream.data, name: '${name}_input');
    final core = ScheduledLaneCompactor<LogicType>(
      clk: localClk,
      reset: localReset,
      maskedLanes: input,
      capture: capture,
      release: release,
      countWidth: _downstream.data.countWidth,
      name: '${name}_core',
    );

    ReadyValidIngressAttachmentPolicy<MaskedLanes<LogicType>>(
      supportsSameCycleReplacement: true,
    ).attach(
      upstream: _upstream,
      canAccept: ~core.occupied | _downstream.ready,
      accept: capture,
      payload: input,
    );
    final offer = cloneTypedPayload(_downstream.data, name: '${name}_offer');
    _connectCompactedLanes(offer, core.compactedLanes);
    ReadyValidEgressAttachmentPolicy<CompactedLanes<LogicType>>().attach(
      downstream: _downstream,
      offerValid: core.occupied,
      payload: offer,
      transfer: release,
    );
    occupied <= core.occupied;
  }
}

/// Compacts framed sparse lanes across a ready/valid transport.
///
/// Lane transformation and retention are delegated to
/// [ScheduledLaneCompactor]. This shell retains only the frame marker and maps
/// ready/valid transfers to explicit schedule actions.
/// {@category Dataflow}
class ReadyValidFramedLaneCompactor<LogicType extends Logic> extends Module {
  /// Number of input and output lanes.
  final int laneCount;

  /// Framed sparse masked input.
  late final ReadyValidInterface<Frame<MaskedLanes<LogicType>>> _upstream;

  /// Framed dense counted output.
  late final IrrevocableReadyValidInterface<Frame<CompactedLanes<LogicType>>>
      _downstream;

  /// High while an output beat is retained.
  Logic get occupied => output('occupied');

  /// Creates a frame-preserving stable-order lane compactor.
  ReadyValidFramedLaneCompactor({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Frame<MaskedLanes<LogicType>>> upstream,
    required ReadyValidInterface<Frame<CompactedLanes<LogicType>>> downstream,
    super.name = 'ready_valid_framed_lane_compactor',
  })  : laneCount = upstream.data.data.laneCount,
        super(
          definitionName: 'ReadyValidFramedLaneCompactor_L'
              '${upstream.data.data.laneCount}_'
              '${upstream.data.data.lanes.elementWidth}_'
              'C${downstream.data.data.countWidth}_'
              '${payloadShapesIdentity([upstream.data, downstream.data])}',
        ) {
    _validateLaneRouting(upstream.data.data, downstream.data.data);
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
    _upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    _downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<Frame<CompactedLanes<LogicType>>>(
        downstream.data.cloneTyped(),
      ),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    addOutput('occupied');

    final capture = Logic(name: '${name}_capture');
    final release = Logic(name: '${name}_release');
    final input = cloneTypedPayload(_upstream.data, name: '${name}_input');
    final core = ScheduledLaneCompactor<LogicType>(
      clk: localClk,
      reset: localReset,
      maskedLanes: input.data,
      capture: capture,
      release: release,
      countWidth: _downstream.data.data.countWidth,
      name: '${name}_core',
    );
    final storedLast = Logic(name: '${name}_stored_last');

    ReadyValidIngressAttachmentPolicy<Frame<MaskedLanes<LogicType>>>(
      supportsSameCycleReplacement: true,
    ).attach(
      upstream: _upstream,
      canAccept: ~core.occupied | _downstream.ready,
      accept: capture,
      payload: input,
    );
    final offer = cloneTypedPayload(_downstream.data, name: '${name}_offer');
    _connectCompactedLanes(offer.data, core.compactedLanes);
    offer.last <= storedLast;
    ReadyValidEgressAttachmentPolicy<Frame<CompactedLanes<LogicType>>>().attach(
      downstream: _downstream,
      offerValid: core.occupied,
      payload: offer,
      transfer: release,
    );
    occupied <= core.occupied;

    Sequential(localClk, reset: localReset, resetValues: {
      storedLast: 0,
    }, [
      If(capture, then: [
        storedLast < input.last,
      ]),
    ]);
  }
}
