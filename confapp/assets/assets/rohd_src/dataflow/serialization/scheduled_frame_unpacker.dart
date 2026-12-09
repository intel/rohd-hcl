// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// scheduled_frame_unpacker.dart
// Protocol-neutral scheduled counted-frame serialization.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/ready_valid_frame.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/utils.dart';

/// Serializes the valid lanes of a counted frame under explicit actions.
///
/// A valid [load] captures [loadFrame]. [advance] consumes the currently
/// selected lane. A valid load takes precedence over advance, allowing a
/// completed frame to be replaced without an idle cycle. Zero and oversized
/// counts are rejected through [invalidCount]. [clear] discards the retained
/// frame. This module has no ready/valid ownership semantics.
/// {@category Dataflow}
class ScheduledFrameUnpacker<LogicType extends Logic> extends Module {
  /// Counted typed-lane frame input port sampled by [load].
  late final CountedFrame<TypedLogicArray<LogicType, LogicValue>> loadFrame;

  /// Frame load action input port.
  late final Logic load;

  /// Current-lane consumption action input port.
  late final Logic advance;

  /// Clear action input port.
  late final Logic clear;

  /// Selected framed element output port.
  late final Frame<LogicType> frame;

  /// Zero-based index of the selected lane.
  Logic get index => output('index');

  /// High while a counted frame is being serialized.
  Logic get active => output('active');

  /// High on the final valid lane, independent of the frame marker.
  Logic get finalElement => output('finalElement');

  /// High when a load declares zero or more than [lanes] valid elements.
  Logic get invalidCount => output('invalidCount');

  /// Number of lanes in [loadFrame].
  final int lanes;

  /// Creates an explicitly scheduled counted-frame unpacker.
  ScheduledFrameUnpacker({
    required Logic clk,
    required Logic reset,
    required CountedFrame<TypedLogicArray<LogicType, LogicValue>> loadFrame,
    required Logic load,
    required Logic advance,
    required Logic clear,
    String name = 'scheduled_frame_unpacker',
  })  : lanes = _frameLaneCount(loadFrame),
        super(
          definitionName: 'ScheduledFrameUnpacker_N'
              '${_frameLaneCount(loadFrame)}_W'
              '${loadFrame.data.elementWidth}_'
              '${payloadShapeIdentity(loadFrame)}',
          name: name,
        ) {
    if (loadFrame.countWidth < widthFor(lanes + 1)) {
      throw ArgumentError.value(
        loadFrame.countWidth,
        'loadFrame.countWidth',
        'Must represent every lane count through $lanes.',
      );
    }
    if (!rohdPayloadsCompatible(loadFrame.data.arrayElements,
        ignoreConstantNames: true)) {
      throw ArgumentError('Frame lanes must have compatible payloads.');
    }

    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    this.loadFrame = addTypedInput('loadFrame', loadFrame);
    this.load = addInput('load', load);
    this.advance = addInput('advance', advance);
    this.clear = addInput('clear', clear);
    frame = addTypedPayloadOutput(
        this,
        'frame',
        Frame<LogicType>(this.loadFrame.data.arrayElements.first.cloneTyped(),
            name: '${name}_frame'));
    addOutput('index', width: widthFor(lanes));
    addOutput('active');
    addOutput('finalElement');
    addOutput('invalidCount');

    final storedData =
        this.loadFrame.data.cloneTyped(name: '${name}_stored_data');
    final storedLast = Logic(name: '${name}_stored_last');
    final storedCount = Logic(
      name: '${name}_stored_count',
      width: this.loadFrame.countWidth,
    );
    final countIsValid = this.loadFrame.validElements.neq(0) &
        this.loadFrame.validElements.lte(lanes);
    final validLoad =
        (this.load & countIsValid & ~this.clear).named('${name}_valid_load');
    final localFinalElement = active &
        index.eq(
          (storedCount - Const(1, width: storedCount.width))
              .getRange(0, index.width),
        );

    frame.data <= storedData.arrayElements.selectIndex(index);
    frame.last <= localFinalElement & storedLast;
    finalElement <= localFinalElement;
    invalidCount <= this.load & ~countIsValid;

    Sequential(clk, reset: reset, resetValues: {
      index: 0,
      active: 0,
      storedLast: 0,
      storedCount: 0,
      for (final lane in storedData.arrayElements) lane: 0,
    }, [
      If(this.clear, then: [
        index < 0,
        active < 0,
        storedLast < 0,
        storedCount < 0,
        for (final lane in storedData.arrayElements) lane < 0,
      ], orElse: [
        If(validLoad, then: [
          storedData < this.loadFrame.data,
          storedLast < this.loadFrame.last,
          storedCount < this.loadFrame.validElements,
          index < 0,
          active < 1,
        ]),
        If(this.advance & active & ~validLoad, then: [
          If(localFinalElement, then: [
            active < 0,
            index < 0,
          ], orElse: [
            index < index + 1,
          ]),
        ]),
      ]),
    ]);
  }
}

int _frameLaneCount<LogicType extends Logic>(
  CountedFrame<TypedLogicArray<LogicType, LogicValue>> frame,
) {
  if (frame.data.dimensions.length != 1 || frame.data.dimensions.single < 1) {
    throw ArgumentError.value(
      frame.data.dimensions,
      'loadFrame.data.dimensions',
      'Must be a one-dimensional array with a positive length.',
    );
  }
  return frame.data.dimensions.single;
}
