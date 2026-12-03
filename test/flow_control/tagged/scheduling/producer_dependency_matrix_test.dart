// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// producer_dependency_matrix_test.dart
// Tests for Producer Dependency Matrix.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('clears producer columns across rows and bypasses dispatch wakeup',
      () async {
    final fixture = _ProducerDependencyMatrixFixture();
    await fixture.buildAndReset();

    fixture
      ..loadRow(slot: 1, dependencies: 0xB)
      ..wakeup(tag: 3);
    expect(fixture.loadChannel.ready.value, LogicValue.one);
    expect(fixture.wakeupChannel.ready.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    fixture.loadChannel.valid.inject(0);
    fixture.wakeupChannel.valid.inject(0);
    await fixture.clk.nextNegedge;

    expect(fixture.matrix.occupiedRows.value.toInt(), 0x2);
    expect(fixture.matrix.dependencyRows[1].value.toInt(), 0x3);
    expect(fixture.matrix.readyRows.value.toInt(), 0);

    fixture.wakeup(tag: 0);
    await fixture.clk.nextPosedge;
    fixture.wakeupChannel.valid.inject(0);
    expect(fixture.matrix.dependencyRows[1].value.toInt(), 0x2);
    expect(fixture.matrix.readyRows.value.toInt(), 0);

    fixture.wakeup(tag: 1);
    await fixture.clk.nextPosedge;
    fixture.wakeupChannel.valid.inject(0);
    expect(fixture.matrix.dependencyRows[1].value.toInt(), 0);
    expect(fixture.matrix.readyRows.value.toInt(), 0x2);

    await Simulator.endSimulation();
  });

  test('cancellation has final priority over a same-cycle load', () async {
    final fixture = _ProducerDependencyMatrixFixture();
    await fixture.buildAndReset();

    fixture
      ..loadRow(slot: 2, dependencies: 0x1)
      ..cancel(mask: 1 << 2);
    await fixture.clk.nextPosedge;
    fixture.loadChannel.valid.inject(0);
    fixture.cancelChannel.valid.inject(0);
    await fixture.clk.nextNegedge;

    expect(fixture.matrix.occupiedRows.value.toInt(), 0);
    expect(fixture.matrix.cancellationMisses.value.toInt(), 0);
    await Simulator.endSimulation();
  });
}

class _ProducerDependencyMatrixFixture {
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final loadChannel = ReadyAndValidInterface<ProducerDependencyEntry>(
      ProducerDependencyEntry(slotWidth: 2, producerCount: 4));
  final wakeupChannel = ReadyAndValidInterface<WakeupEvent<Logic>>(
      WakeupEvent(Logic(), tagWidth: 2));
  final cancelChannel = ReadyAndValidInterface<Logic>(Logic(width: 4));
  late final matrix = ProducerDependencyMatrix(
      clk: clk,
      reset: reset,
      loads: [loadChannel],
      wakeups: [wakeupChannel],
      cancellationMask: cancelChannel,
      capacity: 4,
      producerCount: 4);

  Future<void> buildAndReset() async {
    await matrix.build();
    unawaited(Simulator.run());
    reset.inject(1);
    loadChannel.valid.inject(0);
    wakeupChannel.valid.inject(0);
    cancelChannel.valid.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
  }

  void loadRow({required int slot, required int dependencies}) {
    loadChannel.valid.inject(1);
    loadChannel.data.slot.inject(slot);
    loadChannel.data.dependencies.inject(dependencies);
  }

  void wakeup({required int tag}) {
    wakeupChannel.valid.inject(1);
    wakeupChannel.data.tag.inject(tag);
    wakeupChannel.data.data.inject(0);
    wakeupChannel.data.speculative.inject(0);
  }

  void cancel({required int mask}) {
    cancelChannel.valid.inject(1);
    cancelChannel.data.inject(mask);
  }
}
