// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_multi_issue_queue_test.dart
// Tests ordered multi-dispatch and independent multi-issue behavior.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('dispatches atomically and issues distinct oldest entries', () async {
    final fixture = _MultiIssueFixture();
    await fixture.buildAndReset();
    final systemVerilog = fixture.queue.dumpSystemVerilog();
    expect(systemVerilog, contains('module ReadyValidMultiIssueQueue_'));
    expect(systemVerilog, contains('module MultiAgeMatrixTracker_'));

    await fixture.dispatchBundle([
      const _IssueOperation(operation: 10, destinationTag: 1),
      const _IssueOperation(operation: 20, destinationTag: 2)
    ]);
    expect(fixture.queue.occupancy.value.toInt(), 2);
    expect(fixture.issues[0].valid.value, LogicValue.one);
    expect(fixture.issues[1].valid.value, LogicValue.one);
    expect(fixture.issues[0].data.operation.value.toInt(), 10);
    expect(fixture.issues[1].data.operation.value.toInt(), 20);
    expect(fixture.queue.issueSelections[0].value.toInt(), 1);
    expect(fixture.queue.issueSelections[1].value.toInt(), 2);

    fixture.issues[1].ready.inject(1);
    await Simulator.tick();
    expect(fixture.issues[1].accepted.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    fixture.issues[1].ready.inject(0);
    await Simulator.tick();
    expect(fixture.queue.occupancy.value.toInt(), 1);
    expect(fixture.issues[0].data.operation.value.toInt(), 10,
        reason: 'A stalled older issue remains while another lane accepts.');
    await Simulator.endSimulation();
  });

  test('selects wrapping virtual age without an age matrix', () async {
    final fixture =
        _MultiIssueFixture(ageTrackingPolicy: IssueAgeTrackingPolicy.wrapping);
    await fixture.buildAndReset();
    final systemVerilog = fixture.queue.dumpSystemVerilog();
    expect(systemVerilog, contains('module WrappingAgeSelector_'));
    expect(systemVerilog, isNot(contains('module MultiAgeMatrixTracker_')));

    await fixture.dispatchBundle([
      const _IssueOperation(operation: 30, destinationTag: 3, age: 15),
      const _IssueOperation(operation: 40, destinationTag: 4, age: 0)
    ]);

    expect(fixture.issues[0].data.operation.value.toInt(), 30,
        reason: 'Age 15 is older than age 0 across four-bit rollover.');
    expect(fixture.issues[1].data.operation.value.toInt(), 40);
    await Simulator.endSimulation();
  });

  test('accepts an empty dispatch as a no-op even when full', () async {
    final fixture = _MultiIssueFixture();
    await fixture.buildAndReset();
    Simulator.setMaxSimTime(300);
    await fixture.dispatchBundle([
      const _IssueOperation(operation: 10, destinationTag: 1),
      const _IssueOperation(operation: 20, destinationTag: 2),
    ]);
    await fixture.dispatchBundle([
      const _IssueOperation(operation: 30, destinationTag: 3),
      const _IssueOperation(operation: 40, destinationTag: 4),
    ]);
    fixture.setDispatch([]);
    fixture.dispatch.valid.inject(1);
    await fixture.clk.nextNegedge;
    expect(fixture.queue.full.value, LogicValue.one);
    expect(fixture.dispatch.ready.value, LogicValue.one);
    expect(fixture.queue.invalidDispatchCount.value, LogicValue.zero);
    expect(fixture.queue.dispatchSelections.map((mask) => mask.value.toInt()),
        everyElement(0));
    await fixture.clk.nextPosedge;
    fixture.dispatch.valid.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.queue.occupancy.value.toInt(), 4);
    expect(fixture.queue.occupiedEntries.value.toInt(), 15);
    expect(fixture.issues.first.data.operation.value.toInt(), 10);
    await Simulator.endSimulation();
  });

  test('wakes an operand dispatched in the same cycle', () async {
    final fixture = _MultiIssueFixture();
    await fixture.buildAndReset();

    fixture.setDispatch([
      const _IssueOperation(
          operation: 30,
          destinationTag: 3,
          operand0Tag: 6,
          operand0Ready: false)
    ]);
    fixture.dispatch.valid.inject(1);
    fixture.wakeups[0]
      ..valid.inject(1)
      ..data.tag.inject(6)
      ..data.data.inject(0x66)
      ..data.speculative.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.dispatch.ready.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    fixture.dispatch.valid.inject(0);
    fixture.wakeups[0].valid.inject(0);
    await fixture.clk.nextNegedge;

    expect(fixture.issues[0].valid.value, LogicValue.one);
    expect(fixture.issues[0].data.operation.value.toInt(), 30);
    expect(fixture.issues[0].data.operands[0].ready.value, LogicValue.one);
    expect(fixture.issues[0].data.operands[0].data.value.toInt(), 0x66);
    await Simulator.endSimulation();
  });

  test('accepts destination-less lanes with identical unused tags', () async {
    final fixture = _MultiIssueFixture();
    await fixture.buildAndReset();

    await fixture.dispatchBundle([
      const _IssueOperation(
          operation: 10, destinationTag: 3, destinationValid: false),
      const _IssueOperation(
          operation: 20, destinationTag: 3, destinationValid: false)
    ]);

    expect(fixture.queue.occupancy.value.toInt(), 2);
    expect(fixture.queue.duplicateDispatchTags.value.toInt(), 0);
    expect(fixture.issues[0].data.operation.value.toInt(), 10);
    expect(fixture.issues[1].data.operation.value.toInt(), 20);

    fixture.cancel
      ..valid.inject(1)
      ..data.tag.inject(3);
    await Simulator.tick();
    expect(fixture.queue.cancelMiss.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    fixture.cancel.valid.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.queue.occupancy.value.toInt(), 2);
    await Simulator.endSimulation();
  });

  test('cancels a slot mask and reuses released slots as youngest', () async {
    final fixture = _MultiIssueFixture();
    await fixture.buildAndReset();

    await fixture.dispatchBundle([
      const _IssueOperation(operation: 10, destinationTag: 1),
      const _IssueOperation(operation: 20, destinationTag: 2)
    ]);
    fixture.cancellationMask
      ..valid.inject(1)
      ..data.inject(2);
    await Simulator.tick();
    await fixture.clk.nextPosedge;
    await fixture.clk.nextNegedge;
    fixture.cancellationMask.valid.inject(0);
    await Simulator.tick();
    expect(fixture.queue.occupancy.value.toInt(), 1);

    await fixture.dispatchBundle(
        [const _IssueOperation(operation: 30, destinationTag: 3)]);
    expect(fixture.queue.occupancy.value.toInt(), 2);
    expect(fixture.issues[0].data.operation.value.toInt(), 10);
    expect(fixture.issues[1].data.operation.value.toInt(), 30);

    fixture.cancellationMask
      ..valid.inject(1)
      ..data.inject(8);
    await fixture.clk.nextNegedge;
    expect(fixture.queue.invalidCancellationMask.value.toInt(), 8);
    await Simulator.endSimulation();
  });

  test('dispatches into slots released by same-cycle issue', () async {
    final fixture = _MultiIssueFixture(capacity: 3);
    await fixture.buildAndReset();

    await fixture.dispatchBundle([
      const _IssueOperation(operation: 10, destinationTag: 1),
      const _IssueOperation(operation: 20, destinationTag: 2)
    ]);
    fixture.setDispatch([
      const _IssueOperation(operation: 30, destinationTag: 3),
      const _IssueOperation(operation: 40, destinationTag: 4)
    ]);
    fixture.dispatch.valid.inject(1);
    await Simulator.tick();
    expect(fixture.dispatch.ready.value, LogicValue.zero,
        reason: 'Only one physical slot is initially free.');

    fixture.issues[0].ready.inject(1);
    await Simulator.tick();
    expect(fixture.dispatch.ready.value, LogicValue.one,
        reason: 'The accepted oldest issue frees a second slot atomically.');
    await fixture.clk.nextPosedge;
    fixture.dispatch.valid.inject(0);
    fixture.issues[0].ready.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.queue.occupancy.value.toInt(), 3);
    expect(fixture.queue.occupiedEntries.value.toInt(), 7);
    await Simulator.endSimulation();
  });

  test('quiesce blocks dispatch and issue without discarding entries',
      () async {
    final fixture = _MultiIssueFixture();
    await fixture.buildAndReset();
    await fixture.dispatchBundle(
        [const _IssueOperation(operation: 10, destinationTag: 1)]);

    fixture.quiesce.inject(1);
    fixture
        .setDispatch([const _IssueOperation(operation: 20, destinationTag: 2)]);
    fixture.dispatch.valid.inject(1);
    await Simulator.tick();
    expect(fixture.dispatch.ready.value, LogicValue.zero);
    expect(fixture.issues[0].valid.value, LogicValue.zero);
    expect(fixture.queue.occupancy.value.toInt(), 1);

    fixture.quiesce.inject(0);
    await Simulator.tick();
    expect(fixture.dispatch.ready.value, LogicValue.one);
    expect(fixture.issues[0].valid.value, LogicValue.one);
    await Simulator.endSimulation();
  });
}

class _IssueOperation {
  final int operation;
  final int destinationTag;
  final bool destinationValid;
  final int? age;
  final int operand0Tag;
  final bool operand0Ready;

  const _IssueOperation(
      {required this.operation,
      required this.destinationTag,
      this.destinationValid = true,
      this.age,
      this.operand0Tag = 0,
      this.operand0Ready = true});
}

class _MultiIssueFixture {
  final int capacity;
  final IssueAgeTrackingPolicy ageTrackingPolicy;
  final dispatchLaneCount = 2;
  final issueLaneCount = 2;
  final operandCount = 2;
  final tagWidth = 3;
  final ageWidth = 4;
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final quiesce = Logic();
  late final IrrevocableReadyValidInterface<
      CompactedLanes<ReservationStationEntry<Logic, Logic>>> dispatch;
  late final List<ReadyAndValidInterface<WakeupEvent<Logic>>> wakeups;
  late final ReadyAndValidInterface<WakeupInvalidation> invalidation;
  late final ReadyAndValidInterface<TagCancel> cancel;
  late final ReadyAndValidInterface<Logic> cancellationMask;
  late final List<Logic> structuralReady;
  late final List<ReadyAndValidInterface<ReservationStationEntry<Logic, Logic>>>
      issues;
  late final ReadyValidMultiIssueQueue<Logic, Logic> queue;

  _MultiIssueFixture(
      {this.capacity = 4,
      this.ageTrackingPolicy = IssueAgeTrackingPolicy.matrix}) {
    dispatch = IrrevocableReadyValidInterface(CompactedLanes(
        TypedLogicArray<ReservationStationEntry<Logic, Logic>, LogicValue>(
            [dispatchLaneCount], ({name}) => _entry(name ?? 'dispatchEntry'),
            name: 'dispatchEntries'),
        countWidth: dispatchLaneCount.bitLength,
        name: 'dispatchBundle'));
    wakeups = List.generate(
        2,
        (lane) => ReadyAndValidInterface(WakeupEvent(
            Logic(name: 'wakeupData$lane', width: 8),
            tagWidth: tagWidth,
            name: 'wakeup$lane')));
    invalidation =
        ReadyAndValidInterface(WakeupInvalidation(tagWidth: tagWidth));
    cancel = ReadyAndValidInterface(TagCancel(tagWidth: tagWidth));
    cancellationMask = ReadyAndValidInterface(
        Logic(name: 'cancellationMask', width: capacity));
    structuralReady = List.generate(issueLaneCount,
        (lane) => Logic(name: 'structuralReady$lane', width: capacity));
    issues = List.generate(issueLaneCount,
        (lane) => ReadyAndValidInterface(_entry('issueEntry$lane')));
    queue = ReadyValidMultiIssueQueue(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        dispatch: dispatch,
        wakeups: wakeups,
        invalidation: invalidation,
        cancel: cancel,
        cancellationMask: cancellationMask,
        structuralReady: structuralReady,
        issues: issues,
        capacity: capacity,
        ageTrackingPolicy: ageTrackingPolicy);
  }

  ReservationStationEntry<Logic, Logic> _entry(String name) =>
      ReservationStationEntry(Logic(name: 'operation', width: 8),
          operands: List.generate(
              operandCount,
              (index) => DependencyOperand(Logic(name: 'value', width: 8),
                  tagWidth: tagWidth, name: 'operand$index')),
          tagWidth: tagWidth,
          ageWidth: ageWidth,
          name: name);

  Future<void> buildAndReset() async {
    await queue.build();
    unawaited(Simulator.run());
    reset.inject(1);
    quiesce.inject(0);
    dispatch.valid.inject(0);
    dispatch.data.validCount.inject(0);
    dispatch.data.consumedMask.inject(0);
    for (final entry in dispatch.data.lanes.arrayElements) {
      entry.operation.inject(0);
      entry.destinationTag.inject(0);
      entry.destinationValid.inject(0);
      entry.age.inject(0);
      for (final operand in entry.operands) {
        operand.data.inject(0);
        operand.tag.inject(0);
        operand.ready.inject(0);
        operand.speculative.inject(0);
      }
    }
    for (final wakeup in wakeups) {
      wakeup.valid.inject(0);
      wakeup.data.data.inject(0);
      wakeup.data.tag.inject(0);
      wakeup.data.speculative.inject(0);
    }
    invalidation.valid.inject(0);
    invalidation.data.tag.inject(0);
    cancel.valid.inject(0);
    cancel.data.tag.inject(0);
    cancel.data.reason.inject(0);
    cancellationMask.valid.inject(0);
    cancellationMask.data.inject(0);
    for (final ready in structuralReady) {
      ready.inject((1 << capacity) - 1);
    }
    for (final issue in issues) {
      issue.ready.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);
  }

  void setDispatch(List<_IssueOperation> operations) {
    dispatch.data.validCount.inject(operations.length);
    dispatch.data.consumedMask.inject((1 << operations.length) - 1);
    for (var lane = 0; lane < dispatchLaneCount; lane++) {
      final entry = dispatch.data.lanes.arrayElements[lane];
      final operation = lane < operations.length
          ? operations[lane]
          : const _IssueOperation(operation: 0, destinationTag: 0);
      entry.operation.inject(operation.operation);
      entry.destinationTag.inject(operation.destinationTag);
      entry.destinationValid.inject(operation.destinationValid ? 1 : 0);
      entry.age.inject(operation.age ?? operation.operation);
      entry.operands[0].data.inject(0);
      entry.operands[0].tag.inject(operation.operand0Tag);
      entry.operands[0].ready.inject(operation.operand0Ready ? 1 : 0);
      entry.operands[0].speculative.inject(0);
      entry.operands[1].data.inject(0);
      entry.operands[1].tag.inject(0);
      entry.operands[1].ready.inject(1);
      entry.operands[1].speculative.inject(0);
    }
  }

  Future<void> dispatchBundle(List<_IssueOperation> operations) async {
    await clk.nextNegedge;
    setDispatch(operations);
    dispatch.valid.inject(1);
    await Simulator.tick();
    expect(dispatch.ready.value, LogicValue.one);
    await clk.nextPosedge;
    await clk.nextNegedge;
    dispatch.valid.inject(0);
    await Simulator.tick();
  }
}
