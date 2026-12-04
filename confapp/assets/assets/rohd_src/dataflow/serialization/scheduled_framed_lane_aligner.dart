// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// scheduled_framed_lane_aligner.dart
// Protocol-neutral scheduled framed lane alignment.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/serialization/scheduled_counted_lane_window.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/lane_payloads.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/payloads/ready_valid_frame.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/utils.dart';

/// Aligns framed counted lanes under explicit scheduling actions.
///
/// [write] appends one counted input beat. [start] discards any partial frame,
/// samples [outputOffset], and causes a simultaneous write to replace the old
/// queue. [advance] consumes the currently presented output. Input lanes are
/// read in rotating order from [inputOffset]; the first output of a started
/// frame begins at the sampled output offset. Later outputs begin at lane zero.
///
/// Output generation is backed by [ScheduledCountedLaneWindow]. A generated
/// [alignedFrame] remains stable until [advance] is asserted. This module has
/// no ready/valid ownership semantics.
/// {@category Dataflow}
class ScheduledFramedLaneAligner<LogicType extends Logic> extends Module {
  /// Framed dense counted input port sampled by [write].
  late final Frame<CompactedLanes<LogicType>> inputFrame;

  /// Starts a new frame and clears prior buffered state.
  late final Logic start;

  /// Appends [inputFrame] to the scheduled queue.
  late final Logic write;

  /// Consumes the currently presented [alignedFrame].
  late final Logic advance;

  /// Physical lane containing the first input stream lane.
  late final Logic inputOffset;

  /// Physical lane used by the first output after [start].
  late final Logic outputOffset;

  /// Maximum number of stream lanes selected for the next presentation.
  late final Logic advanceCount;

  /// Registered framed masked-lane presentation.
  late final Frame<MaskedLanes<LogicType>> alignedFrame;

  /// High while [alignedFrame] is available for an advance.
  Logic get presenting => output('presenting');

  /// Whether one complete input beat can be written.
  Logic get canWrite => output('canWrite');

  /// Number of stream lanes retained by the internal window.
  Logic get bufferedCount => output('bufferedCount');

  /// High when a written input declares an invalid lane count.
  Logic get invalidInputCount => output('invalidInputCount');

  /// Number of physical input and output lanes.
  final int laneCount;

  /// Number of complete input beats retained.
  final int bufferBeats;

  /// Creates an explicitly scheduled framed lane aligner.
  ScheduledFramedLaneAligner({
    required Logic clk,
    required Logic reset,
    required Frame<CompactedLanes<LogicType>> inputFrame,
    required Logic start,
    required Logic write,
    required Logic advance,
    required Logic inputOffset,
    required Logic outputOffset,
    required Logic advanceCount,
    this.bufferBeats = 2,
    String name = 'scheduled_framed_lane_aligner',
  })  : laneCount = inputFrame.data.laneCount,
        super(
          definitionName: 'ScheduledFramedLaneAligner_L'
              '${inputFrame.data.laneCount}_B$bufferBeats'
              '_W${inputFrame.data.lanes.elementWidth}_'
              'I${inputOffset.width}_O${outputOffset.width}_'
              'A${advanceCount.width}_${payloadShapeIdentity(inputFrame)}',
          name: name,
        ) {
    if (bufferBeats < 1) {
      throw ArgumentError.value(
        bufferBeats,
        'bufferBeats',
        'Must retain at least one beat.',
      );
    }
    if (!rohdPayloadsCompatible(inputFrame.data.lanes.arrayElements,
        ignoreConstantNames: true)) {
      throw ArgumentError('Input lanes must have compatible payloads.');
    }

    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    this.inputFrame = addTypedInput('inputFrame', inputFrame);
    this.start = addInput('start', start);
    this.write = addInput('write', write);
    this.advance = addInput('advance', advance);
    this.inputOffset = addInput(
      'inputOffset',
      inputOffset,
      width: inputOffset.width,
    );
    this.outputOffset = addInput(
      'outputOffset',
      outputOffset,
      width: outputOffset.width,
    );
    this.advanceCount = addInput(
      'advanceCount',
      advanceCount,
      width: advanceCount.width,
    );
    alignedFrame = addTypedPayloadOutput(
      this,
      'alignedFrame',
      Frame<MaskedLanes<LogicType>>(
        MaskedLanes<LogicType>(
          this.inputFrame.data.lanes.cloneTyped(name: '${name}_aligned_lanes'),
          Logic(name: '${name}_aligned_mask', width: laneCount),
          name: '${name}_aligned_payload',
        ),
        name: '${name}_aligned_frame',
      ),
    );
    addOutput('presenting');
    addOutput('canWrite');
    addOutput(
      'bufferedCount',
      width: widthFor((laneCount * bufferBeats) + 1),
    );
    addOutput('invalidInputCount');

    final capacity = laneCount * bufferBeats;
    final queueCountWidth = widthFor(capacity + 1);
    final arithmeticWidth = max(
          queueCountWidth,
          max(
            this.advanceCount.width,
            max(this.outputOffset.width, this.inputOffset.width),
          ),
        ) +
        1;
    final normalizedInputOffset =
        _normalizedOffset(this.inputOffset, arithmeticWidth);
    final rotatedLanes =
        TypedLogicArray<_ScheduledFramedLane<LogicType>, LogicValue>(
      [laneCount],
      ({name}) => _ScheduledFramedLane<LogicType>(
        this.inputFrame.data.lanes.arrayElements.first.cloneTyped(name: 'data'),
        name: name,
      ),
      name: '${name}_rotated_lanes',
    );
    final rotatedInput = CompactedLanes<_ScheduledFramedLane<LogicType>>(
      rotatedLanes,
      countWidth: this.inputFrame.data.countWidth,
      name: '${name}_rotated_input',
    );
    rotatedInput.validCount <= this.inputFrame.data.validCount;
    rotatedInput.consumedMask <= this.inputFrame.data.consumedMask;
    for (var streamLane = 0; streamLane < laneCount; streamLane++) {
      final sourceIndex =
          normalizedInputOffset + Const(streamLane, width: arithmeticWidth);
      final wrappedSourceIndex = mux(
        sourceIndex.gte(Const(laneCount, width: arithmeticWidth)),
        sourceIndex - Const(laneCount, width: arithmeticWidth),
        sourceIndex,
      );
      Logic selected = Const(
        0,
        width: this.inputFrame.data.lanes.elementWidth,
      );
      for (var physicalLane = laneCount - 1;
          physicalLane >= 0;
          physicalLane--) {
        selected = mux(
          wrappedSourceIndex.eq(physicalLane),
          this.inputFrame.data.lanes.arrayElements[physicalLane],
          selected,
        );
      }
      rotatedLanes.arrayElements[streamLane].data <= selected;
      rotatedLanes.arrayElements[streamLane].last <=
          this.inputFrame.last &
              this.inputFrame.data.validCount.eq(streamLane + 1);
    }

    final outputOccupied = Logic(name: '${name}_output_occupied');
    final outputConsumed =
        Logic(name: '${name}_output_consumed', width: queueCountWidth);
    final effectiveAdvance =
        (this.advance & outputOccupied & ~this.start).named(
      '${name}_effective_advance',
    );
    final queue = ScheduledCountedLaneWindow<_ScheduledFramedLane<LogicType>>(
      clk: clk,
      reset: reset,
      inputLanes: rotatedInput,
      load: this.start & this.write,
      write: ~this.start & this.write,
      advance: effectiveAdvance,
      advanceCount: outputConsumed,
      clear: this.start & ~this.write,
      bufferBeats: bufferBeats,
      name: '${name}_window',
    );

    final firstOutputPending = Logic(name: '${name}_first_output_pending');
    final frameOutputOffset = Logic(
      name: '${name}_frame_output_offset',
      width: this.outputOffset.width,
    );
    final current = queue.bufferedCount.zeroExtend(arithmeticWidth);
    final consumedCount = mux(
      effectiveAdvance,
      outputConsumed.zeroExtend(arithmeticWidth),
      Const(0, width: arithmeticWidth),
    );
    final remainingCount = current - consumedCount;
    final captureQueueOffset = consumedCount;
    final captureQueueCount = remainingCount;
    final captureFirstOutputPending = mux(
      effectiveAdvance,
      Const(0),
      firstOutputPending,
    );
    final normalizedOutputOffset =
        _normalizedOffset(frameOutputOffset, arithmeticWidth);
    final firstOutputOffset = mux(
      captureFirstOutputPending,
      normalizedOutputOffset,
      Const(0, width: arithmeticWidth),
    );
    final outputSpace =
        Const(laneCount, width: arithmeticWidth) - firstOutputOffset;
    final requestedAdvance = this.advanceCount.zeroExtend(arithmeticWidth);
    final clampedAdvance = mux(
      requestedAdvance.eq(0),
      Const(1, width: arithmeticWidth),
      requestedAdvance,
    );
    final limitedAdvance = mux(
      clampedAdvance.lte(captureQueueCount),
      clampedAdvance,
      captureQueueCount,
    );
    final initialOffer = mux(
      limitedAdvance.lte(outputSpace),
      limitedAdvance,
      outputSpace,
    );
    var offeredCount = initialOffer;
    Logic offeredLast = Const(0);
    for (var lane = laneCount - 1; lane >= 0; lane--) {
      Logic queuedLast = Const(0);
      for (var source = capacity - 1; source >= 0; source--) {
        queuedLast = mux(
          (captureQueueOffset + Const(lane, width: arithmeticWidth))
              .eq(Const(source, width: arithmeticWidth)),
          queue.bufferedLanes.arrayElements[source].last,
          queuedLast,
        );
      }
      final endsOffer =
          queuedLast & Const(lane, width: arithmeticWidth).lt(initialOffer);
      offeredCount = mux(
        endsOffer,
        Const(lane + 1, width: arithmeticWidth),
        offeredCount,
      );
      offeredLast = endsOffer | offeredLast;
    }
    final captureOutput = ~this.start &
        (~outputOccupied | effectiveAdvance) &
        captureQueueCount.neq(0);

    presenting <= outputOccupied & ~this.start;
    canWrite <= this.start | queue.canWrite;
    bufferedCount <= queue.bufferedCount;
    invalidInputCount <= queue.invalidInputCount;

    Sequential(clk, reset: reset, resetValues: {
      firstOutputPending: 1,
      frameOutputOffset: 0,
      outputOccupied: 0,
      outputConsumed: 0,
      alignedFrame.data.validMask: 0,
      alignedFrame.last: 0,
      for (final lane in alignedFrame.data.lanes.arrayElements) lane: 0,
    }, [
      If(this.start, then: [
        firstOutputPending < 1,
        frameOutputOffset < this.outputOffset,
        outputOccupied < 0,
      ]),
      If(captureOutput, then: [
        firstOutputPending < 0,
        outputOccupied < 1,
        outputConsumed < offeredCount.getRange(0, queueCountWidth),
        alignedFrame.data.validMask <
            _outputMask(firstOutputOffset, offeredCount),
        alignedFrame.last < offeredLast,
        for (var destination = 0; destination < laneCount; destination++)
          alignedFrame.data.lanes.arrayElements[destination] <
              _outputLane(
                destination: destination,
                outputOffset: firstOutputOffset,
                offeredCount: offeredCount,
                queueOffset: captureQueueOffset,
                queueLanes: queue.bufferedLanes.arrayElements,
              ),
      ]),
      If(effectiveAdvance & ~captureOutput, then: [
        outputOccupied < 0,
      ]),
    ]);
  }

  Logic _normalizedOffset(Logic offset, int width) {
    final wideOffset = offset.zeroExtend(width);
    return mux(
      wideOffset.lt(Const(laneCount, width: width)),
      wideOffset,
      Const(0, width: width),
    );
  }

  Logic _outputMask(Logic outputOffset, Logic offeredCount) {
    Logic mask = Const(0, width: laneCount);
    for (var lane = laneCount - 1; lane >= 0; lane--) {
      final streamLane = Const(lane, width: outputOffset.width) - outputOffset;
      final valid = Const(lane, width: outputOffset.width).gte(outputOffset) &
          streamLane.lt(offeredCount);
      mask = mux(valid, mask | Const(1 << lane, width: laneCount), mask);
    }
    return mask;
  }

  Logic _outputLane({
    required int destination,
    required Logic outputOffset,
    required Logic offeredCount,
    required Logic queueOffset,
    required List<_ScheduledFramedLane<LogicType>> queueLanes,
  }) {
    final width = outputOffset.width;
    Logic lane = Const(0, width: queueLanes.first.data.width);
    for (var streamLane = laneCount - 1; streamLane >= 0; streamLane--) {
      final atDestination = outputOffset + Const(streamLane, width: width);
      for (var source = queueLanes.length - 1; source >= 0; source--) {
        lane = mux(
          atDestination.eq(destination) &
              Const(streamLane, width: width).lt(offeredCount) &
              (queueOffset + Const(streamLane, width: width))
                  .eq(Const(source, width: width)),
          queueLanes[source].data,
          lane,
        );
      }
    }
    return lane;
  }
}

class _ScheduledFramedLane<LogicType extends Logic> extends LogicStructure {
  LogicType get data => elements[0] as LogicType;

  Logic get last => elements[1];

  _ScheduledFramedLane(LogicType data, {String? name})
      : super(
          [data, Logic(name: 'last')],
          name: name ?? '${data.name}_scheduled_framed_lane',
        );

  _ScheduledFramedLane._clone(LogicStructure original, {String? name})
      : super(
          original.elements.map((element) => element.cloneTyped()).toList(),
          name: name ?? original.name,
        );

  @override
  _ScheduledFramedLane<LogicType> clone({String? name}) =>
      _ScheduledFramedLane<LogicType>._clone(this, name: name);
}
