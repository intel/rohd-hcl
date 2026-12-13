// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_physical_register_state_test.dart
// Tests reusable physical-register state composition.
//
// 2026 September 6
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('reserves, writes, clears, and reads a physical register', () async {
    final fixture = _PhysicalStateFixture();
    await fixture.buildAndReset();

    await fixture.markBusy(3);
    await Simulator.tick();
    expect(fixture.dut.queryBusy.single.value, LogicValue.one);

    fixture.driveWriteback(destination: 3, value: 0x5a);
    await Simulator.tick();
    expect(fixture.dut.suppressedWritebacks.value.toInt(), 0);
    expect(fixture.dut.readValues.single.value.toInt(), 0x5a);

    await fixture.clk.nextPosedge;
    fixture.writebacks.single.valid.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.dut.queryBusy.single.value, LogicValue.zero);
    expect(fixture.dut.readValues.single.value.toInt(), 0x5a);
    await Simulator.endSimulation();
  });

  test('drains exceptional writebacks without changing physical state',
      () async {
    final fixture = _PhysicalStateFixture();
    await fixture.buildAndReset();

    await fixture.markBusy(4);
    fixture.driveWriteback(destination: 4, value: 0xa5, exception: true);
    await Simulator.tick();
    expect(fixture.dut.suppressedWritebacks.value.toInt(), 1);
    expect(fixture.writebacks.single.ready.value, LogicValue.one);

    await fixture.clk.nextPosedge;
    fixture.writebacks.single.valid.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.dut.queryBusy.single.value, LogicValue.one);
    expect(fixture.dut.readValues.single.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('holds eligible writebacks behind wakeup backpressure', () async {
    final fixture = _PhysicalStateFixture(withWakeup: true);
    await fixture.buildAndReset();

    await fixture.markBusy(5);
    fixture.driveWriteback(destination: 5, value: 0x3c);
    fixture.wakeup!.ready.inject(0);
    await Simulator.tick();
    expect(fixture.writebacks.single.ready.value, LogicValue.zero);
    expect(fixture.wakeup!.valid.value, LogicValue.one);

    fixture.wakeup!.ready.inject(1);
    await Simulator.tick();
    expect(fixture.writebacks.single.ready.value, LogicValue.one);
    expect(fixture.wakeup!.valid.value, LogicValue.one);
    expect(fixture.wakeup!.data.tag.value.toInt(), 5);
    expect(fixture.wakeup!.data.data.value.toInt(), 0x3c);

    await fixture.clk.nextPosedge;
    fixture.writebacks.single.valid.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.dut.queryBusy.single.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('atomically restores the busy bitmap when configured', () async {
    final fixture = _PhysicalStateFixture(withRestore: true);
    await fixture.buildAndReset();

    await fixture.markBusy(1);
    fixture.restore!.data.inject(1 << 6);
    fixture.restore!.valid.inject(1);
    await Simulator.tick();
    expect(fixture.restore!.ready.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    fixture.restore!.valid.inject(0);
    await fixture.clk.nextNegedge;

    fixture.readTag.inject(6);
    await Simulator.tick();
    expect(fixture.dut.queryBusy.single.value, LogicValue.one);
    expect(fixture.dut.stateTransactionCapabilities.supportsRestore, isTrue);
    expect(fixture.dut.stateTransactionCapabilities.atomicRestore, isTrue);
    await Simulator.endSimulation();
  });
}

class _PhysicalStateFixture {
  static const capacity = 8;
  static const tagWidth = 3;
  static const valueWidth = 8;

  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final readTag = Logic(width: tagWidth);
  final markBusyStreams = [
    ReadyAndValidInterface(Logic(width: tagWidth)),
  ];
  final writebacks = [
    ReadyAndValidInterface(
      ExecutionWritebackEvent(
        Logic(width: valueWidth),
        destinationWidth: tagWidth,
        domainWidth: 1,
      ),
    ),
  ];
  late final ReadyValidInterface<WakeupEvent<Logic>>? wakeup;
  late final ReadyValidInterface<Logic>? restore;
  late final ReadyValidPhysicalRegisterState<Logic> dut;

  _PhysicalStateFixture({bool withWakeup = false, bool withRestore = false}) {
    wakeup = withWakeup
        ? ReadyAndValidInterface(
            WakeupEvent(Logic(width: valueWidth), tagWidth: tagWidth),
          )
        : null;
    restore =
        withRestore ? ReadyAndValidInterface(Logic(width: capacity)) : null;
    dut = ReadyValidPhysicalRegisterState<Logic>(
      clk: clk,
      reset: reset,
      markBusy: markBusyStreams,
      writebacks: writebacks,
      readTags: [readTag],
      wakeups: wakeup == null ? const [] : [wakeup!],
      restore: restore,
      valueWidth: valueWidth,
      capacity: capacity,
      wakeupValue: wakeup == null ? null : (writeback) => writeback.result,
      policyIdentity: wakeup == null ? 'default' : 'extractResult',
    );
  }

  Future<void> buildAndReset() async {
    await dut.build();
    unawaited(Simulator.run());
    reset.inject(1);
    readTag.inject(0);
    markBusyStreams.single
      ..valid.inject(0)
      ..data.inject(0);
    writebacks.single
      ..valid.inject(0)
      ..data.inject(0);
    wakeup?.ready.inject(0);
    restore
      ?..valid.inject(0)
      ..data.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
  }

  Future<void> markBusy(int tag) async {
    markBusyStreams.single
      ..data.inject(tag)
      ..valid.inject(1);
    await clk.nextPosedge;
    markBusyStreams.single.valid.inject(0);
    await clk.nextNegedge;
    readTag.inject(tag);
  }

  void driveWriteback({
    required int destination,
    required int value,
    bool exception = false,
  }) {
    writebacks.single.data
      ..result.inject(value)
      ..destination.inject(destination)
      ..domain.inject(0)
      ..exception.inject(exception ? 1 : 0)
      ..replay.inject(0);
    writebacks.single.valid.inject(1);
  }
}
