// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_order_window_retirement_adapter_test.dart
// Tests oldest-token adaptation for rewindable order windows.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('offers and retires each oldest token exactly once', () async {
    const capacity = 4;
    const laneCount = 2;
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final flush = Logic();
    final quiesce = Logic();
    final enqueue = IrrevocableReadyValidInterface(CompactedLanes(
        TypedLogicArray<Logic, LogicValue>(
            [laneCount], ({name}) => Logic(name: name, width: 4),
            name: 'orderInputLanes'),
        countWidth: laneCount.bitLength,
        name: 'orderInput'));
    final retire = ReadyAndValidInterface(
        Logic(name: 'retireCount', width: capacity.bitLength));
    final rewind = ReadyAndValidInterface(OrderedTag(
        tagWidth: (capacity - 1).bitLength,
        ageWidth: (capacity - 1).bitLength + 2,
        name: 'rewind'));
    final order = ReadyAndValidInterface(Logic(name: 'order', width: 4));
    final window = ReadyValidRewindableOrderWindow(
        clk: clk,
        reset: reset,
        flush: flush,
        enqueue: enqueue,
        retire: retire,
        rewind: rewind,
        capacity: capacity);
    final adapter = ReadyValidOrderWindowRetirementAdapter(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        headWindow: window.headWindow,
        order: order,
        retire: retire);
    await window.build();
    await adapter.build();
    final systemVerilog = adapter.dumpSystemVerilog();
    expect(systemVerilog,
        contains('module ReadyValidOrderWindowRetirementAdapter_'));
    unawaited(Simulator.run());

    reset.inject(1);
    flush.inject(0);
    quiesce.inject(0);
    enqueue.valid.inject(0);
    enqueue.data.validCount.inject(0);
    enqueue.data.consumedMask.inject(0);
    rewind.valid.inject(0);
    rewind.data.tag.inject(0);
    rewind.data.age.inject(0);
    order.ready.inject(0);
    for (final lane in enqueue.data.lanes.arrayElements) {
      lane.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);
    await clk.nextNegedge;

    enqueue.data.lanes.arrayElements[0].inject(5);
    enqueue.data.lanes.arrayElements[1].inject(6);
    enqueue.data.validCount.inject(2);
    enqueue.data.consumedMask.inject(3);
    enqueue.valid.inject(1);
    await clk.nextPosedge;
    await clk.nextNegedge;
    enqueue.valid.inject(0);
    await Simulator.tick();
    expect(window.occupancy.value.toInt(), 2);

    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(order.valid.value, LogicValue.one);
    expect(order.data.value.toInt(), 5);
    expect(adapter.busy.value, LogicValue.one);

    quiesce.inject(1);
    await Simulator.tick();
    expect(adapter.quiesced.value, LogicValue.zero,
        reason: 'An irrevocable order offer must drain before rewind.');
    final orderAccepted = order.accepted.nextPosedge;
    order.ready.inject(1);
    await orderAccepted;
    await clk.nextPosedge;
    await clk.nextNegedge;
    order.ready.inject(0);
    expect(adapter.retire.valid.value, LogicValue.one);
    expect(adapter.retire.data.value.toInt(), 1);
    expect(adapter.quiesced.value, LogicValue.zero);

    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(window.occupancy.value.toInt(), 1);
    expect(adapter.quiesced.value, LogicValue.one);

    quiesce.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(order.valid.value, LogicValue.one);
    expect(order.data.value.toInt(), 6);
    order.ready.inject(1);
    await clk.nextPosedge;
    await clk.nextNegedge;
    order.ready.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(window.occupancy.value.toInt(), 0);
    expect(order.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });
}
