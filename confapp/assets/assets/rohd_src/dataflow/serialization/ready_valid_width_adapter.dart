// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_width_adapter.dart
// Ready/valid shells for scheduled framed width conversion.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/serialization/ready_valid_typed_frame_packer.dart';
import 'package:rohd_hcl/src/dataflow/serialization/scheduled_frame_unpacker.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/ready_valid_frame.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/utils.dart';

int _laneCount(int wideWidth, int narrowWidth, String parameterName) {
  if (wideWidth <= narrowWidth || wideWidth % narrowWidth != 0) {
    throw ArgumentError.value(
      '$wideWidth/$narrowWidth',
      parameterName,
      'Widths must be an integral widening ratio.',
    );
  }
  return wideWidth ~/ narrowWidth;
}

/// Packs narrow framed beats into wider counted framed beats.
///
/// Scalar lanes are adapted to [ScheduledTypedFramePacker], which owns all
/// collection and partial-group handling shared with
/// [ReadyValidTypedFramePacker]. This shell maps ready/valid transfers to its
/// write and release actions.
/// {@category Dataflow}
class ReadyValidFramePacker extends Module {
  /// Narrow framed input.
  late final ReadyValidInterface<Frame<Logic>> _upstream;

  /// Wide counted framed output.
  late final IrrevocableReadyValidInterface<CountedFrame<Logic>> _downstream;

  /// Number of narrow lanes in every wide output beat.
  final int lanes;

  /// Index of the lane currently collecting input.
  Logic get index => output('index');

  /// Whether a packed output beat awaits acceptance.
  Logic get outputOccupied => output('outputOccupied');

  /// Module clock.
  @protected
  late final Logic clk;

  /// Module reset.
  @protected
  late final Logic reset;

  /// Creates a narrow-to-wide frame adapter.
  ReadyValidFramePacker({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Frame<Logic>> upstream,
    required ReadyValidInterface<CountedFrame<Logic>> downstream,
    String name = 'ready_valid_frame_packer',
  })  : lanes = _laneCount(
          downstream.data.data.width,
          upstream.data.data.width,
          'widths',
        ),
        super(
          definitionName: 'ReadyValidFramePacker_W${upstream.data.data.width}'
              '_To_W${downstream.data.data.width}_'
              '${payloadShapesIdentity([upstream.data, downstream.data])}',
          name: name,
        ) {
    if (downstream.data.countWidth < widthFor(lanes + 1)) {
      throw ArgumentError.value(
        downstream.data.countWidth,
        'countWidth',
        'Must represent every lane count through $lanes.',
      );
    }
    this.clk = addInput('clk', clk);
    this.reset = addInput('reset', reset);
    addOutput('index', width: widthFor(lanes));
    addOutput('outputOccupied');
    _upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    _downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<CountedFrame<Logic>>(
        downstream.data.cloneTyped(),
      ),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final inputAccepted = Logic(name: '${name}_input_accepted');
    final outputAccepted = Logic(name: '${name}_output_accepted');
    final input = cloneTypedPayload(_upstream.data, name: '${name}_input');
    final core = ScheduledTypedFramePacker<Logic>(
      clk: this.clk,
      reset: this.reset,
      element: input.data,
      last: input.last,
      write: inputAccepted,
      release: outputAccepted,
      clear: Const(0),
      lanes: lanes,
      countWidth: _downstream.data.countWidth,
      name: '${name}_core',
    );

    ReadyValidIngressAttachmentPolicy<Frame<Logic>>(
      supportsSameCycleReplacement: true,
    ).attach(
      upstream: _upstream,
      canAccept: core.canWrite,
      accept: inputAccepted,
      payload: input,
    );
    final offer = cloneTypedPayload(_downstream.data, name: '${name}_offer');
    offer.data <= core.packedFrame.data.packed;
    offer.last <= core.packedFrame.last;
    offer.validElements <= core.packedFrame.validElements;
    ReadyValidEgressAttachmentPolicy<CountedFrame<Logic>>().attach(
      downstream: _downstream,
      offerValid: core.outputOccupied,
      payload: offer,
      transfer: outputAccepted,
    );
    index <= core.index;
    outputOccupied <= core.outputOccupied;
  }
}

/// Unpacks counted wide framed beats into narrow framed beats.
///
/// Packed scalar lanes are adapted to [ScheduledFrameUnpacker], which owns
/// count validation, selection, and frame-terminal policy. This shell maps
/// ready/valid transfers to its load and advance actions.
/// {@category Dataflow}
class ReadyValidFrameUnpacker extends Module {
  /// Wide counted framed input.
  late final ReadyValidInterface<CountedFrame<Logic>> _upstream;

  /// Narrow framed output.
  late final IrrevocableReadyValidInterface<Frame<Logic>> _downstream;

  /// Number of narrow lanes in each wide input beat.
  final int lanes;

  /// Index of the narrow lane currently offered.
  Logic get index => output('index');

  /// High when an accepted input declared zero or too many valid lanes.
  Logic get invalidCount => output('invalidCount');

  /// Module clock.
  @protected
  late final Logic clk;

  /// Module reset.
  @protected
  late final Logic reset;

  /// Creates a wide-to-narrow frame adapter.
  ReadyValidFrameUnpacker({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<CountedFrame<Logic>> upstream,
    required ReadyValidInterface<Frame<Logic>> downstream,
    String name = 'ready_valid_frame_unpacker',
  })  : lanes = _laneCount(
          upstream.data.data.width,
          downstream.data.data.width,
          'widths',
        ),
        super(
          definitionName: 'ReadyValidFrameUnpacker_W'
              '${upstream.data.data.width}'
              '_To_W${downstream.data.data.width}_'
              '${payloadShapesIdentity([upstream.data, downstream.data])}',
          name: name,
        ) {
    if (upstream.data.countWidth < widthFor(lanes + 1)) {
      throw ArgumentError.value(
        upstream.data.countWidth,
        'upstream.data.countWidth',
        'Must represent every lane count through $lanes.',
      );
    }
    this.clk = addInput('clk', clk);
    this.reset = addInput('reset', reset);
    addOutput('index', width: widthFor(lanes));
    addOutput('invalidCount');
    _upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    _downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<Frame<Logic>>(
        downstream.data.cloneTyped(),
      ),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final input = cloneTypedPayload(_upstream.data, name: '${name}_input');
    final typedLanes = LogicArray(
      [lanes],
      _downstream.data.data.width,
      name: '${name}_input_lanes',
    );
    for (var lane = 0; lane < lanes; lane++) {
      typedLanes.arrayElements[lane] <=
          input.data.getRange(
            lane * _downstream.data.data.width,
            (lane + 1) * _downstream.data.data.width,
          );
    }
    final typedFrame = CountedFrame<TypedLogicArray<Logic, LogicValue>>(
      typedLanes,
      countWidth: _upstream.data.countWidth,
      name: '${name}_typed_input',
    );
    typedFrame.last <= input.last;
    typedFrame.validElements <= input.validElements;

    final inputAccepted = Logic(name: '${name}_input_accepted');
    final outputAccepted = Logic(name: '${name}_output_accepted');
    final core = ScheduledFrameUnpacker<Logic>(
      clk: this.clk,
      reset: this.reset,
      loadFrame: typedFrame,
      load: inputAccepted,
      advance: outputAccepted,
      clear: Const(0),
      name: '${name}_core',
    );

    ReadyValidIngressAttachmentPolicy<CountedFrame<Logic>>(
      supportsSameCycleReplacement: true,
    ).attach(
      upstream: _upstream,
      canAccept: ~core.active | (outputAccepted & core.finalElement),
      accept: inputAccepted,
      payload: input,
    );
    final offer = cloneTypedPayload(_downstream.data, name: '${name}_offer');
    offer.data <= core.frame.data;
    offer.last <= core.frame.last;
    ReadyValidEgressAttachmentPolicy<Frame<Logic>>().attach(
      downstream: _downstream,
      offerValid: core.active,
      payload: offer,
      transfer: outputAccepted,
    );
    index <= core.index;
    invalidCount <= core.invalidCount;
  }
}
