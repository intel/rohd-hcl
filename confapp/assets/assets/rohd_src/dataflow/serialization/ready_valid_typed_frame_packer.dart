// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_typed_frame_packer.dart
// Ready/valid shell for scheduled typed frame collection.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/serialization/scheduled_typed_frame_packer.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/ready_valid_frame.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/utils.dart';

export 'scheduled_typed_frame_packer.dart';

/// Packs framed typed beats into counted frames of typed lanes.
///
/// [ScheduledTypedFramePacker] owns collection, terminal handling, and
/// zero-padding. This shell maps accepted input and output transfers to its
/// write and release actions. Any [Logic] type, including a [LogicStructure],
/// may be used as one lane.
/// {@category Dataflow}
class ReadyValidTypedFramePacker<LogicType extends Logic> extends Module {
  /// Number of typed lanes collected per output beat.
  final int lanes;

  /// Framed typed input.
  late final ReadyValidInterface<Frame<LogicType>> _upstream;

  /// Counted frame of typed lanes.
  late final IrrevocableReadyValidInterface<
      CountedFrame<TypedLogicArray<LogicType, LogicValue>>> _downstream;

  /// Index of the lane currently collecting input.
  Logic get index => output('index');

  /// Whether an output group awaits acceptance.
  Logic get outputOccupied => output('outputOccupied');

  /// Creates a typed-lane frame packer.
  ReadyValidTypedFramePacker({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Frame<LogicType>> upstream,
    required ReadyValidInterface<
            CountedFrame<TypedLogicArray<LogicType, LogicValue>>>
        downstream,
    String name = 'ready_valid_typed_frame_packer',
  })  : lanes = downstream.data.data.arrayElements.length,
        super(
          definitionName: 'ReadyValidTypedFramePacker_N'
              '${downstream.data.data.arrayElements.length}_'
              '${payloadShapesIdentity([upstream.data, downstream.data])}',
          name: name,
        ) {
    if (lanes < 1) {
      throw ArgumentError.value(lanes, 'lanes', 'Must be positive.');
    }
    if (downstream.data.data.dimensions.length != 1 ||
        downstream.data.data.arrayElements.any((element) =>
            !rohdPayloadsCompatible([upstream.data.data, element],
                ignoreConstantNames: true))) {
      throw ArgumentError('Input and output lane payloads must match.');
    }
    if (downstream.data.countWidth < widthFor(lanes + 1)) {
      throw ArgumentError.value(
        downstream.data.countWidth,
        'countWidth',
        'Must represent every lane count through $lanes.',
      );
    }
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    addOutput('index', width: widthFor(lanes));
    addOutput('outputOccupied');
    _upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    _downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<
          CountedFrame<TypedLogicArray<LogicType, LogicValue>>>(
        downstream.data.cloneTyped(),
      ),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final inputAccepted = Logic(name: '${name}_input_accepted');
    final outputAccepted = Logic(name: '${name}_output_accepted');
    final input = cloneTypedPayload(_upstream.data, name: '${name}_input');
    final core = ScheduledTypedFramePacker<LogicType>(
      clk: localClk,
      reset: localReset,
      element: input.data,
      last: input.last,
      write: inputAccepted,
      release: outputAccepted,
      clear: Const(0),
      lanes: lanes,
      countWidth: _downstream.data.countWidth,
      name: '${name}_core',
    );

    ReadyValidIngressAttachmentPolicy<Frame<LogicType>>(
      supportsSameCycleReplacement: true,
    ).attach(
      upstream: _upstream,
      canAccept: core.canWrite,
      accept: inputAccepted,
      payload: input,
    );
    final offer = cloneTypedPayload(_downstream.data, name: '${name}_offer');
    for (var lane = 0; lane < lanes; lane++) {
      offer.data.arrayElements[lane] <=
          core.packedFrame.data.arrayElements[lane];
    }
    offer.last <= core.packedFrame.last;
    offer.validElements <= core.packedFrame.validElements;
    ReadyValidEgressAttachmentPolicy<
            CountedFrame<TypedLogicArray<LogicType, LogicValue>>>()
        .attach(
      downstream: _downstream,
      offerValid: core.outputOccupied,
      payload: offer,
      transfer: outputAccepted,
    );
    index <= core.index;
    outputOccupied <= core.outputOccupied;
  }
}
