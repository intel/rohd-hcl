// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// in_flight_window_core_test.dart
// Tests protocol-neutral bounded in-flight accounting.
//
// 2026 October 10
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  for (final (capacity, expectedWidth) in [(1, 1), (2, 2), (4, 3)]) {
    test('uses a safe occupancy width for capacity $capacity', () async {
      final window = InFlightWindowCore(
        clk: Logic(),
        reset: Logic(),
        issue: Logic(),
        retireCount: Logic(width: 3),
        maximumInFlight: capacity,
      );
      await window.build();

      expect(window.occupancy.width, expectedWidth);
      expect(window.acceptedRetireCount.width, expectedWidth);
      expect(
        window.inputs.keys,
        containsAll(['clk', 'reset', 'issue', 'retireCount']),
      );
    });
  }

  test('saturates retirements and permits a same-cycle replacement', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final issue = Logic();
    final retireCount = Logic(width: 2);
    final window = InFlightWindowCore(
      clk: clk,
      reset: reset,
      issue: issue,
      retireCount: retireCount,
      maximumInFlight: 2,
    );
    await window.build();
    unawaited(Simulator.run());

    reset.inject(1);
    issue.inject(0);
    retireCount.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    expect(window.quiescent.value, LogicValue.one);
    expect(window.canAccept.value, LogicValue.one);

    issue.inject(1);
    await clk.nextPosedge;
    await clk.nextPosedge;
    expect(window.occupancy.value.toInt(), 2);
    expect(window.full.value, LogicValue.one);
    expect(window.canAccept.value, LogicValue.zero);

    await clk.nextPosedge;
    expect(
      window.occupancy.value.toInt(),
      2,
      reason: 'An issue request cannot overflow a full window.',
    );

    retireCount.inject(1);
    await clk.nextPosedge;
    expect(window.canAccept.previousValue, LogicValue.one);
    expect(
      window.occupancy.value.toInt(),
      2,
      reason: 'One retirement admits one same-cycle replacement.',
    );

    issue.inject(0);
    retireCount.inject(3);
    await clk.nextPosedge;
    expect(window.invalidRetire.previousValue, LogicValue.one);
    expect(window.acceptedRetireCount.previousValue!.toInt(), 2);
    expect(window.occupancy.value.toInt(), 0);
    expect(window.quiescent.value, LogicValue.one);

    issue.inject(1);
    retireCount.inject(1);
    await clk.nextPosedge;
    expect(
      window.invalidRetire.previousValue,
      LogicValue.one,
      reason: 'Retirement is evaluated before the same-cycle issue.',
    );
    expect(window.occupancy.value.toInt(), 1);

    issue.inject(0);
    retireCount.inject(0);
    await Simulator.endSimulation();
  });

  test('builds beneath a parent-owned hardware boundary', () async {
    final harness = _InFlightWindowHarness(
      Logic(),
      Logic(),
      Logic(),
      Logic(width: 2),
    );
    await harness.build();

    expect(
      harness.outputs.keys,
      containsAll(['occupancy', 'canAccept', 'quiescent', 'invalidRetire']),
    );
    expect(
      harness.dumpSystemVerilog(),
      contains('module InFlightWindowCore_M4_R2'),
    );
  });
}

class _InFlightWindowHarness extends Module {
  _InFlightWindowHarness(Logic clk, Logic reset, Logic issue, Logic retireCount)
      : super(definitionName: 'InFlightWindowHarness') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    issue = addInput('issue', issue);
    retireCount = addInput(
      'retireCount',
      retireCount,
      width: retireCount.width,
    );
    final window = InFlightWindowCore(
      clk: clk,
      reset: reset,
      issue: issue,
      retireCount: retireCount,
      maximumInFlight: 4,
    );
    addOutput('occupancy', width: window.occupancy.width) <= window.occupancy;
    addOutput('canAccept') <= window.canAccept;
    addOutput('quiescent') <= window.quiescent;
    addOutput('invalidRetire') <= window.invalidRetire;
  }
}
