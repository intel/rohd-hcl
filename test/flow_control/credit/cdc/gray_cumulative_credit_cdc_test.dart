// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// gray_cumulative_credit_cdc_test.dart
// Tests Gray-coded cumulative credit return CDC behavior.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('accumulates credits and supports coordinated reset epochs', () async {
    final sourceClk = SimpleClockGenerator(10).clk;
    final destinationClk = SimpleClockGenerator(14).clk;
    final sourceReset = Logic();
    final destinationReset = Logic();
    final sourceCreditReturned = Logic();
    final sourceQuiesce = Logic();
    final returned = ReadyAndValidInterface<CreditReturnEvent>(
        CreditReturnEvent(countWidth: 4));
    final bridge = GrayCumulativeCreditCdc(
        sourceClk: sourceClk,
        destinationClk: destinationClk,
        sourceReset: sourceReset,
        destinationReset: destinationReset,
        sourceCreditReturned: sourceCreditReturned,
        sourceQuiesce: sourceQuiesce,
        downstream: returned,
        counterWidth: 4,
        maximumOutstanding: 6);
    await bridge.build();
    unawaited(Simulator.run());

    sourceReset.inject(1);
    destinationReset.inject(1);
    sourceQuiesce.inject(1);
    sourceCreditReturned.inject(0);
    returned.ready.inject(0);
    await sourceClk.nextPosedge;
    await sourceClk.nextPosedge;
    sourceReset.inject(0);
    destinationReset.inject(0);
    sourceQuiesce.inject(0);

    for (var cycle = 0;
        cycle < 12 && bridge.sourceReady.value != LogicValue.one;
        cycle++) {
      await sourceClk.nextPosedge;
    }
    expect(bridge.sourceReady.value, LogicValue.one);

    // Accumulate five unit events while the destination is stalled.
    for (var event = 0; event < 5; event++) {
      sourceCreditReturned.inject(1);
      await sourceClk.nextPosedge;
      expect(bridge.sourceRejected.previousValue, LogicValue.zero);
    }
    sourceCreditReturned.inject(0);

    for (var cycle = 0;
        cycle < 12 && returned.valid.value != LogicValue.one;
        cycle++) {
      await destinationClk.nextPosedge;
    }
    expect(returned.valid.value, LogicValue.one);
    final heldCount = returned.data.count.value;
    await destinationClk.nextPosedge;
    await destinationClk.nextPosedge;
    expect(returned.valid.value, LogicValue.one);
    expect(returned.data.count.value, heldCount);

    returned.ready.inject(1);
    var firstEpochCredits = 0;
    for (var cycle = 0; cycle < 12 && firstEpochCredits < 5; cycle++) {
      await destinationClk.nextPosedge;
      if (returned.valid.previousValue == LogicValue.one &&
          returned.ready.previousValue == LogicValue.one) {
        firstEpochCredits += returned.data.count.previousValue!.toInt();
      }
    }
    expect(firstEpochCredits, 5);

    // Quiesce and drain before resetting either domain.
    sourceQuiesce.inject(1);
    await sourceClk.nextPosedge;
    expect(bridge.sourceReady.value, LogicValue.zero);
    for (var cycle = 0;
        cycle < 12 && bridge.destinationDrained.value != LogicValue.one;
        cycle++) {
      await destinationClk.nextPosedge;
    }
    expect(bridge.destinationDrained.value, LogicValue.one);

    sourceReset.inject(1);
    destinationReset.inject(1);
    await sourceClk.nextPosedge;
    await sourceClk.nextPosedge;
    sourceReset.inject(0);
    destinationReset.inject(0);
    sourceQuiesce.inject(0);
    for (var cycle = 0;
        cycle < 12 && bridge.sourceReady.value != LogicValue.one;
        cycle++) {
      await sourceClk.nextPosedge;
    }
    expect(bridge.sourceReady.value, LogicValue.one);

    for (var event = 0; event < 2; event++) {
      sourceCreditReturned.inject(1);
      await sourceClk.nextPosedge;
    }
    sourceCreditReturned.inject(0);
    var secondEpochCredits = 0;
    for (var cycle = 0; cycle < 12 && secondEpochCredits < 2; cycle++) {
      await destinationClk.nextPosedge;
      if (returned.valid.previousValue == LogicValue.one &&
          returned.ready.previousValue == LogicValue.one) {
        secondEpochCredits += returned.data.count.previousValue!.toInt();
      }
    }
    expect(secondEpochCredits, 2);
    await Simulator.endSimulation();
  });
}
