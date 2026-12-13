// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_completion_retirement_test.dart
// Tests independent tagged completion buffering and ordered retirement.
//
// 2026 August 30
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('buffers out-of-order completions and selects by tag', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ValidThenReadyInterface<TaggedCompletion<Logic>>(
        TaggedCompletion(Logic(name: 'result', width: 8), tagWidth: 2));
    final cancel = ReadyAndValidInterface(TagCancel(tagWidth: 2));
    final selectedTag = Logic(width: 2);
    final downstream = ReadyAndValidInterface<TaggedCompletion<Logic>>(
        TaggedCompletion(Logic(name: 'selectedResult', width: 8), tagWidth: 2));
    final buffer = ReadyValidTaggedCompletionBuffer(
        clk: clk,
        reset: reset,
        upstream: upstream,
        cancel: cancel,
        selectedTag: selectedTag,
        downstream: downstream,
        tagCount: 3,
        depthPerTag: 2);
    await buffer.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    upstream.data.data.inject(0);
    upstream.data.tag.inject(0);
    upstream.data.finalBeat.inject(0);
    cancel.valid.inject(0);
    cancel.data.tag.inject(0);
    cancel.data.reason.inject(0);
    selectedTag.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.data.inject(0x11);
    upstream.data.tag.inject(1);
    upstream.data.finalBeat.inject(1);
    await clk.nextPosedge;
    upstream.data.data.inject(0x20);
    upstream.data.tag.inject(0);
    upstream.data.finalBeat.inject(0);
    await clk.nextPosedge;
    upstream.data.data.inject(0x21);
    upstream.data.finalBeat.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);

    selectedTag.inject(0);
    downstream.ready.inject(1);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.data.value.toInt(), 0x20);
    expect(downstream.data.finalBeat.value, LogicValue.zero);
    await clk.nextPosedge;
    expect(downstream.data.data.value.toInt(), 0x21);
    expect(downstream.data.finalBeat.value, LogicValue.one);
    await clk.nextPosedge;

    selectedTag.inject(1);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.data.value.toInt(), 0x11);
    await clk.nextPosedge;
    expect(buffer.empty.value, LogicValue.one);
    expect(buffer.occupancy.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('retirement consumes the order token only on a final beat', () async {
    final order = IrrevocableReadyValidInterface<Logic>(
        Logic(name: 'orderTag', width: 2));
    final completion = IrrevocableReadyValidInterface<TaggedCompletion<Logic>>(
        TaggedCompletion(Logic(name: 'result', width: 8), tagWidth: 2));
    final downstream = ReadyAndValidInterface<TaggedCompletion<Logic>>(
        TaggedCompletion(Logic(name: 'retiredResult', width: 8), tagWidth: 2));
    final selector = ReadyValidRetirementSelector(
        order: order, completion: completion, downstream: downstream);
    await selector.build();

    order.valid.inject(1);
    order.data.inject(1);
    completion.valid.inject(1);
    completion.data.tag.inject(1);
    completion.data.data.inject(0x31);
    completion.data.finalBeat.inject(0);
    downstream.ready.inject(1);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.one);
    expect(completion.ready.value, LogicValue.one);
    expect(order.ready.value, LogicValue.zero);

    completion.data.data.inject(0x32);
    completion.data.finalBeat.inject(1);
    await Simulator.tick();
    expect(order.ready.value, LogicValue.one);
    expect(downstream.data.data.value.toInt(), 0x32);

    completion.data.tag.inject(2);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.zero);
    expect(completion.ready.value, LogicValue.zero);
    expect(selector.tagMismatch.value, LogicValue.one);
  });

  test('retains the selected completion while output is stalled', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ValidThenReadyInterface(
        TaggedCompletion(Logic(name: 'result', width: 8), tagWidth: 1));
    final cancel = ReadyAndValidInterface(TagCancel(tagWidth: 1));
    final selectedTag = Logic();
    final downstream = ReadyAndValidInterface(
        TaggedCompletion(Logic(name: 'selectedResult', width: 8), tagWidth: 1));
    final buffer = ReadyValidTaggedCompletionBuffer(
        clk: clk,
        reset: reset,
        upstream: upstream,
        cancel: cancel,
        selectedTag: selectedTag,
        downstream: downstream,
        tagCount: 2,
        depthPerTag: 1);
    await buffer.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    cancel.valid.inject(0);
    cancel.data.tag.inject(0);
    cancel.data.reason.inject(0);
    downstream.ready.inject(0);
    selectedTag.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    for (final (tag, value) in [(0, 0x10), (1, 0x20)]) {
      upstream.data.tag.inject(tag);
      upstream.data.data.inject(value);
      upstream.data.finalBeat.inject(1);
      upstream.valid.inject(1);
      await clk.nextPosedge;
    }
    upstream.valid.inject(0);
    selectedTag.inject(0);
    await clk.nextNegedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.tag.value.toInt(), 0);
    expect(downstream.data.data.value.toInt(), 0x10);
    await clk.nextPosedge;

    selectedTag.inject(1);
    await Simulator.tick();
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.tag.value.toInt(), 0);
    expect(downstream.data.data.value.toInt(), 0x10,
        reason: 'Changing the selector cannot alter an irrevocable offer.');

    downstream.ready.inject(1);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(downstream.data.tag.value.toInt(), 1);
    expect(downstream.data.data.value.toInt(), 0x20);
    await Simulator.endSimulation();
  });

  test('cancellation waits for a stalled output to transfer', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ValidThenReadyInterface(
        TaggedCompletion(Logic(name: 'result', width: 8), tagWidth: 1));
    final cancel = ReadyAndValidInterface(TagCancel(tagWidth: 1));
    final selectedTag = Logic();
    final downstream = ReadyAndValidInterface(
        TaggedCompletion(Logic(name: 'selectedResult', width: 8), tagWidth: 1));
    final buffer = ReadyValidTaggedCompletionBuffer(
        clk: clk,
        reset: reset,
        upstream: upstream,
        cancel: cancel,
        selectedTag: selectedTag,
        downstream: downstream,
        tagCount: 2,
        depthPerTag: 2);
    await buffer.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    cancel.valid.inject(0);
    cancel.data.tag.inject(0);
    cancel.data.reason.inject(0);
    selectedTag.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.valid.inject(1);
    upstream.data.tag.inject(0);
    upstream.data.data.inject(0x10);
    upstream.data.finalBeat.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    await clk.nextNegedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.data.value.toInt(), 0x10);
    await clk.nextPosedge;
    await clk.nextNegedge;

    cancel.valid.inject(1);
    cancel.data.tag.inject(0);
    await Simulator.tick();
    expect(cancel.ready.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.data.value.toInt(), 0x10);

    downstream.ready.put(1);
    expect(cancel.ready.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.one,
        reason: 'A stalled offer transfers before cancellation.');
    expect(downstream.data.data.value.toInt(), 0x10);
    await clk.nextPosedge;
    downstream.ready.inject(0);
    await clk.nextNegedge;
    expect(buffer.empty.value, LogicValue.one);
    expect(cancel.ready.value, LogicValue.one);
    expect(buffer.cancelMiss.value, LogicValue.one);
    await clk.nextPosedge;
    cancel.valid.inject(0);
    await clk.nextNegedge;
    expect(buffer.empty.value, LogicValue.one);

    upstream.valid.inject(1);
    upstream.data.tag.inject(0);
    upstream.data.data.inject(0x55);
    cancel.valid.inject(1);
    await Simulator.tick();
    expect(upstream.ready.value, LogicValue.one);
    expect(buffer.completionCanceled.value, LogicValue.one);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    cancel.valid.inject(0);
    await clk.nextNegedge;
    expect(buffer.empty.value, LogicValue.one);
    await Simulator.endSimulation();
  });
}
