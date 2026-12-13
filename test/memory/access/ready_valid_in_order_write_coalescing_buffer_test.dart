// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_in_order_write_coalescing_buffer_test.dart
// Tests in-order byte-masked write coalescing behavior.
//
// 2026 October 30
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Harness {
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final drainEnable = Logic();
  late final ReadyAndValidInterface<ByteMaskedWriteRequest> upstream;
  late final ReadyAndValidInterface<ByteMaskedWriteRequest> downstream;
  late final ReadyValidInOrderWriteCoalescingBuffer buffer;

  _Harness() {
    upstream = ReadyAndValidInterface(
      ByteMaskedWriteRequest(addrWidth: 12, dataWidth: 32, name: 'input'),
    );
    downstream = ReadyAndValidInterface(
      ByteMaskedWriteRequest(addrWidth: 12, dataWidth: 32, name: 'output'),
    );
    buffer = ReadyValidInOrderWriteCoalescingBuffer(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      drainEnable: drainEnable,
      capacity: 3,
    );
  }

  Future<void> start() async {
    await buffer.build();
    unawaited(Simulator.run());
    reset.inject(1);
    drainEnable.inject(0);
    upstream
      ..valid.inject(0)
      ..data.address.inject(0)
      ..data.data.inject(0)
      ..data.byteEnable.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    await Simulator.tick();
  }

  Future<void> push(int address, int data, int byteEnable) async {
    do {
      await clk.nextNegedge;
    } while (upstream.ready.value != LogicValue.one);
    upstream
      ..valid.inject(1)
      ..data.address.inject(address)
      ..data.data.inject(data)
      ..data.byteEnable.inject(byteEnable);
    await Simulator.tick();
    await clk.nextPosedge;
    upstream.valid.inject(0);
    await Simulator.tick();
  }

  Future<void> drainOne() async {
    await clk.nextNegedge;
    drainEnable.inject(1);
    downstream.ready.inject(1);
    await Simulator.tick();
    await clk.nextPosedge;
    drainEnable.inject(0);
    downstream.ready.inject(0);
    await Simulator.tick();
  }
}

void main() {
  tearDown(Simulator.reset);

  test('merges byte enables while retaining the first write drain position',
      () async {
    final harness = _Harness();
    await harness.start();
    try {
      await harness.push(0x100, 0x0000bbaa, 0x3);
      await harness.push(0x104, 0x44332211, 0xf);
      await harness.clk.nextNegedge;
      harness.upstream
        ..valid.inject(1)
        ..data.address.inject(0x100)
        ..data.data.inject(0xddcc0000)
        ..data.byteEnable.inject(0xc);
      await Simulator.tick();
      expect(harness.buffer.coalescedWrite.value, LogicValue.one);
      expect(harness.buffer.allocatedWrite.value, LogicValue.zero);
      await harness.clk.nextPosedge;
      harness.upstream.valid.inject(0);
      await Simulator.tick();

      expect(harness.buffer.occupancy.value.toInt(), 2);

      await harness.clk.nextNegedge;
      harness.drainEnable.inject(1);
      harness.downstream.ready.inject(0);
      await Simulator.tick();
      expect(harness.downstream.valid.value, LogicValue.one);
      expect(harness.downstream.data.address.value.toInt(), 0x100);
      expect(harness.downstream.data.data.value.toInt(), 0xddccbbaa);
      expect(harness.downstream.data.byteEnable.value.toInt(), 0xf);

      await harness.drainOne();
      harness.drainEnable.inject(1);
      await Simulator.tick();
      expect(harness.downstream.data.address.value.toInt(), 0x104);
      expect(harness.downstream.data.data.value.toInt(), 0x44332211);
      await harness.drainOne();
      expect(harness.buffer.empty.value, LogicValue.one);
    } finally {
      await Simulator.endSimulation();
    }
  });

  test('does not mutate an irrevocably stalled drain head', () async {
    final harness = _Harness();
    await harness.start();
    try {
      await harness.push(0x180, 0x000000aa, 0x1);
      await harness.clk.nextNegedge;
      harness.drainEnable.inject(1);
      await Simulator.tick();
      expect(harness.downstream.valid.value, LogicValue.one);

      harness.upstream
        ..valid.inject(1)
        ..data.address.inject(0x180)
        ..data.data.inject(0x0000bb00)
        ..data.byteEnable.inject(0x2);
      await Simulator.tick();
      expect(harness.buffer.coalesceBlockedByHead.value, LogicValue.one);
      expect(harness.buffer.coalescedWrite.value, LogicValue.zero);
      expect(harness.buffer.allocatedWrite.value, LogicValue.one);
      await harness.clk.nextPosedge;
      harness.upstream.valid.inject(0);
      await Simulator.tick();
      expect(harness.buffer.occupancy.value.toInt(), 2);

      expect(harness.downstream.data.data.value.toInt(), 0x000000aa);
      expect(harness.downstream.data.byteEnable.value.toInt(), 0x1);
    } finally {
      await Simulator.endSimulation();
    }
  });

  test('reuses a full buffer slot when draining and accepting a new write',
      () async {
    final harness = _Harness();
    await harness.start();
    try {
      await harness.push(0x100, 0x00000001, 0x1);
      await harness.push(0x104, 0x00000002, 0x1);
      await harness.push(0x108, 0x00000003, 0x1);
      expect(harness.buffer.full.value, LogicValue.one);

      await harness.clk.nextNegedge;
      harness
        ..drainEnable.inject(1)
        ..downstream.ready.inject(1)
        ..upstream.valid.inject(1)
        ..upstream.data.address.inject(0x10c)
        ..upstream.data.data.inject(0x00000004)
        ..upstream.data.byteEnable.inject(0x1);
      await Simulator.tick();
      expect(harness.upstream.ready.value, LogicValue.one);
      expect(harness.buffer.allocatedWrite.value, LogicValue.one);
      await harness.clk.nextPosedge;
      harness
        ..drainEnable.inject(0)
        ..downstream.ready.inject(0)
        ..upstream.valid.inject(0);
      await Simulator.tick();

      expect(harness.buffer.occupancy.value.toInt(), 3);
      harness.drainEnable.inject(1);
      await Simulator.tick();
      expect(harness.downstream.data.address.value.toInt(), 0x104);
      await harness.drainOne();
      harness.drainEnable.inject(1);
      await Simulator.tick();
      expect(harness.downstream.data.address.value.toInt(), 0x108);
      await harness.drainOne();
      harness.drainEnable.inject(1);
      await Simulator.tick();
      expect(harness.downstream.data.address.value.toInt(), 0x10c);
      await harness.drainOne();
      expect(harness.buffer.empty.value, LogicValue.one);
    } finally {
      await Simulator.endSimulation();
    }
  });
}
