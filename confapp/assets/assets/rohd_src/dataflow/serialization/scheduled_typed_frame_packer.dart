// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// scheduled_typed_frame_packer.dart
// Protocol-neutral scheduled typed frame collection.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/ready_valid_frame.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/utils.dart';

/// Collects framed typed elements under explicit scheduling actions.
///
/// [write] stores [element] in the current lane and samples [last].
/// A terminal input or a full group makes [packedFrame] available.
/// [release] discards the available group. A completing write and release may
/// replace a group without an idle cycle. Partial terminal groups are padded
/// with zero-valued high lanes. This module has no ready/valid ownership
/// semantics.
/// {@category Dataflow}
class ScheduledTypedFramePacker<LogicType extends Logic> extends Module {
  /// Typed element input port sampled by [write].
  late final LogicType element;

  /// Terminal marker input port sampled by [write].
  late final Logic last;

  /// Element write action input port.
  late final Logic write;

  /// Packed-group release action input port.
  late final Logic release;

  /// Clear action input port.
  late final Logic clear;

  /// Retained counted frame output port.
  late final CountedFrame<TypedLogicArray<LogicType, LogicValue>> packedFrame;

  /// Index at which the next written element is stored.
  Logic get index => output('index');

  /// Whether [packedFrame] contains a completed group.
  Logic get outputOccupied => output('outputOccupied');

  /// Whether an element may be written in the current cycle.
  Logic get canWrite => output('canWrite');

  /// Number of elements collected per full group.
  final int lanes;

  /// Width of [CountedFrame.validElements].
  final int countWidth;

  /// Creates an explicitly scheduled typed frame packer.
  ScheduledTypedFramePacker({
    required Logic clk,
    required Logic reset,
    required LogicType element,
    required Logic last,
    required Logic write,
    required Logic release,
    required Logic clear,
    required this.lanes,
    required this.countWidth,
    String name = 'scheduled_typed_frame_packer',
  }) : super(
          definitionName: 'ScheduledTypedFramePacker_N$lanes'
              '_W${element.width}_C${countWidth}_'
              '${payloadShapeIdentity(element)}',
          name: name,
        ) {
    if (lanes < 1) {
      throw ArgumentError.value(lanes, 'lanes', 'Must be positive.');
    }
    if (countWidth < widthFor(lanes + 1)) {
      throw ArgumentError.value(
        countWidth,
        'countWidth',
        'Must represent every lane count through $lanes.',
      );
    }

    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    this.element = addTypedInput('element', element);
    this.last = addInput('last', last);
    this.write = addInput('write', write);
    this.release = addInput('releaseAction', release);
    this.clear = addInput('clear', clear);
    final packedPrototype =
        CountedFrame<TypedLogicArray<LogicType, LogicValue>>(
      TypedLogicArray<LogicType, LogicValue>(
        [lanes],
        this.element.cloneTyped,
        name: '${name}_lanes',
      ),
      countWidth: countWidth,
      name: '${name}_packed_frame',
    );
    packedFrame = addTypedPayloadOutput(this, 'packedFrame', packedPrototype);
    addOutput('index', width: widthFor(lanes));
    addOutput('outputOccupied');
    addOutput('canWrite');

    final localCanWrite = ~outputOccupied | this.release;
    final effectiveWrite = (this.write & localCanWrite & ~this.clear).named(
      '${name}_effective_write',
    );
    final completesGroup =
        (this.last | index.eq(lanes - 1)).named('${name}_completes_group');

    canWrite <= localCanWrite;

    Sequential(clk, reset: reset, resetValues: {
      index: 0,
      outputOccupied: 0,
      packedFrame.last: 0,
      packedFrame.validElements: 0,
      for (final lane in packedFrame.data.arrayElements) lane: 0,
    }, [
      If(this.clear, then: [
        index < 0,
        outputOccupied < 0,
        packedFrame.last < 0,
        packedFrame.validElements < 0,
        for (final lane in packedFrame.data.arrayElements) lane < 0,
      ], orElse: [
        If(effectiveWrite, then: [
          for (var lane = 0; lane < lanes; lane++)
            If(index.eq(lane), then: [
              packedFrame.data.arrayElements[lane] < this.element,
            ]),
          If(completesGroup, then: [
            index < 0,
            outputOccupied < 1,
            packedFrame.last < this.last,
            packedFrame.validElements <
                index.zeroExtend(countWidth) + Const(1, width: countWidth),
            If(this.last, then: [
              for (var finalLane = 0; finalLane < lanes - 1; finalLane++)
                If(index.eq(finalLane), then: [
                  for (var lane = finalLane + 1; lane < lanes; lane++)
                    packedFrame.data.arrayElements[lane] < 0,
                ]),
            ]),
          ], orElse: [
            index < index + 1,
          ]),
        ]),
        If(this.release & ~(effectiveWrite & completesGroup), then: [
          outputOccupied < 0,
        ]),
      ]),
    ]);
  }
}
