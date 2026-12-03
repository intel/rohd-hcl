// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_issue_queue_test.dart
// Tests oldest-ready issue, wakeup, structural eligibility, and cancellation.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/memory/associative/associative_match_selector.dart';
import 'package:rohd_hcl/rohd_hcl.dart' hide AssociativeMatchSelector;
import 'package:test/test.dart';

Logic _highestAgeSelection(
        {required Logic eligible,
        required Logic olderThan,
        required List<Logic> ages,
        required String name}) =>
    AssociativeMatchSelector(
            matchVector: eligible,
            selectionValues: ages,
            preference: higherAssociativeSelectionValue,
            selectionName: 'higherAge',
            name: '${name}_higher_age')
        .selectedOneHot;

Logic _allEligibleSelection(
        {required Logic eligible,
        required Logic olderThan,
        required List<Logic> ages,
        required String name}) =>
    eligible;

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('a custom scalar selector also requires a policy name', () {
    expect(() => _IssueQueueFixture(selectionGenerator: _highestAgeSelection),
        throwsArgumentError);
  });

  test('issues the oldest ready entry after dependency wakeup', () async {
    final fixture = _IssueQueueFixture();
    await fixture.buildAndReset();
    expect(fixture.queue.dumpSystemVerilog(),
        contains('module ReadyValidIssueQueue_'));

    fixture.dispatchEntry(
        operation: 10,
        destinationTag: 1,
        age: 0,
        operandTags: [5, 0],
        operandReady: [false, true]);
    await fixture.clk.nextPosedge;
    fixture.dispatchEntry(
        operation: 20,
        destinationTag: 2,
        age: 1,
        operandTags: [0, 0],
        operandReady: [true, true]);
    await fixture.clk.nextPosedge;
    fixture.dispatch.valid.inject(0);

    fixture.offerWakeup(0, tag: 5, data: 42);
    await fixture.clk.nextPosedge;
    fixture.wakeups[0].valid.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.issue.valid.value, LogicValue.one);
    expect(fixture.issue.data.operation.value.toInt(), 10);
    expect(fixture.issue.data.operands[0].data.value.toInt(), 42);

    fixture.issue.ready.inject(1);
    await fixture.clk.nextPosedge;
    fixture.issue.ready.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.issue.data.operation.value.toInt(), 20);
    expect(fixture.queue.occupancy.value.toInt(), 1);
    await Simulator.endSimulation();
  });

  test('separates structural eligibility from oldest-ready selection',
      () async {
    final fixture = _IssueQueueFixture();
    await fixture.buildAndReset();

    fixture.dispatchEntry(
        operation: 11,
        destinationTag: 1,
        age: 0,
        operandTags: [0, 0],
        operandReady: [true, true]);
    await fixture.clk.nextPosedge;
    fixture.dispatchEntry(
        operation: 22,
        destinationTag: 2,
        age: 1,
        operandTags: [0, 0],
        operandReady: [true, true]);
    await fixture.clk.nextPosedge;
    fixture.dispatch.valid.inject(0);
    fixture.structuralReady.inject(0x6);
    await fixture.clk.nextNegedge;

    expect(fixture.issue.valid.value, LogicValue.one);
    expect(fixture.issue.data.operation.value.toInt(), 22);
    expect(fixture.queue.eligibleEntries.value.toInt(), 0x2);
    await Simulator.endSimulation();
  });

  test('blocks duplicate tags and replaces a canceled entry', () async {
    final fixture = _IssueQueueFixture();
    await fixture.buildAndReset();

    fixture.dispatchEntry(
        operation: 3,
        destinationTag: 3,
        age: 0,
        operandTags: [0, 0],
        operandReady: [true, true]);
    await fixture.clk.nextPosedge;
    fixture.dispatchEntry(
        operation: 4,
        destinationTag: 3,
        age: 1,
        operandTags: [0, 0],
        operandReady: [true, true]);
    await fixture.clk.nextNegedge;
    expect(fixture.dispatch.ready.value, LogicValue.zero);
    expect(fixture.queue.duplicateDispatchTag.value, LogicValue.one);

    fixture.cancel.valid.inject(1);
    fixture.cancel.data.tag.inject(3);
    fixture.dispatchEntry(
        operation: 5,
        destinationTag: 4,
        age: 2,
        operandTags: [0, 0],
        operandReady: [true, true]);
    await fixture.clk.nextPosedge;
    fixture.cancel.valid.inject(0);
    fixture.dispatch.valid.inject(0);
    await fixture.clk.nextNegedge;

    expect(fixture.queue.occupancy.value.toInt(), 1);
    expect(fixture.issue.data.operation.value.toInt(), 5);
    expect(fixture.issue.data.destinationTag.value.toInt(), 4);
    expect(fixture.queue.cancelMiss.previousValue, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('allows destination-less work with identical unused tags', () async {
    final fixture = _IssueQueueFixture();
    await fixture.buildAndReset();

    fixture.dispatchEntry(
        operation: 3,
        destinationTag: 5,
        destinationValid: false,
        age: 0,
        operandTags: [0, 0],
        operandReady: [true, true]);
    await fixture.clk.nextPosedge;
    fixture.dispatchEntry(
        operation: 4,
        destinationTag: 5,
        destinationValid: false,
        age: 1,
        operandTags: [0, 0],
        operandReady: [true, true]);
    await fixture.clk.nextNegedge;

    expect(fixture.dispatch.ready.value, LogicValue.one);
    expect(fixture.queue.duplicateDispatchTag.value, LogicValue.zero);
    await fixture.clk.nextPosedge;
    fixture.dispatch.valid.inject(0);
    fixture.cancel.valid.inject(1);
    fixture.cancel.data.tag.inject(5);
    await Simulator.tick();
    expect(fixture.queue.cancelMiss.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    fixture.cancel.valid.inject(0);
    await fixture.clk.nextNegedge;

    expect(fixture.queue.occupancy.value.toInt(), 2);
    expect(fixture.issue.data.operation.value.toInt(), 3);
    await Simulator.endSimulation();
  });

  test('invalidates speculative readiness before issue', () async {
    final fixture = _IssueQueueFixture();
    await fixture.buildAndReset();

    fixture.dispatchEntry(
        operation: 8,
        destinationTag: 1,
        age: 0,
        operandTags: [6, 0],
        operandReady: [true, true],
        speculativeOperands: [true, false]);
    await fixture.clk.nextPosedge;
    fixture.dispatchEntry(
        operation: 9,
        destinationTag: 2,
        age: 1,
        operandTags: [0, 0],
        operandReady: [true, true]);
    await fixture.clk.nextPosedge;
    fixture.dispatch.valid.inject(0);

    fixture.invalidation.valid.inject(1);
    fixture.invalidation.data.tag.inject(6);
    await fixture.clk.nextPosedge;
    fixture.invalidation.valid.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.issue.data.operation.value.toInt(), 9);

    fixture.offerWakeup(0, tag: 6, data: 55);
    await fixture.clk.nextPosedge;
    fixture.wakeups[0].valid.inject(0);
    await fixture.clk.nextNegedge;
    expect(fixture.issue.data.operation.value.toInt(), 8);
    expect(fixture.issue.data.operands[0].data.value.toInt(), 55);
    await Simulator.endSimulation();
  });

  test('supports a named virtual-age selection policy', () async {
    final fixture = _IssueQueueFixture(
        selectionGenerator: _highestAgeSelection, selectionName: 'higherAge');
    await fixture.buildAndReset();

    fixture.dispatchEntry(
        operation: 1,
        destinationTag: 1,
        age: 1,
        operandTags: [0, 0],
        operandReady: [true, true]);
    await fixture.clk.nextPosedge;
    fixture.dispatchEntry(
        operation: 2,
        destinationTag: 2,
        age: 5,
        operandTags: [0, 0],
        operandReady: [true, true]);
    await fixture.clk.nextPosedge;
    fixture.dispatch.valid.inject(0);
    await fixture.clk.nextNegedge;

    expect(fixture.issue.data.operation.value.toInt(), 2);
    await Simulator.endSimulation();
  });

  test('normalizes and diagnoses a malformed multi-hot policy', () async {
    final fixture = _IssueQueueFixture(
        selectionGenerator: _allEligibleSelection,
        selectionName: 'allEligible');
    await fixture.buildAndReset();

    fixture.dispatchEntry(
        operation: 1,
        destinationTag: 1,
        age: 0,
        operandTags: [0, 0],
        operandReady: [true, true]);
    await fixture.clk.nextPosedge;
    fixture.dispatchEntry(
        operation: 2,
        destinationTag: 2,
        age: 1,
        operandTags: [0, 0],
        operandReady: [true, true]);
    await fixture.clk.nextPosedge;
    fixture.dispatch.valid.inject(0);
    await fixture.clk.nextNegedge;

    expect(fixture.queue.multipleIssueSelections.value, LogicValue.one);
    expect(fixture.issue.data.operation.value.toInt(), 1);
    fixture.issue.ready.inject(1);
    await fixture.clk.nextPosedge;
    fixture.issue.ready.inject(0);
    expect(fixture.queue.occupancy.value.toInt(), 1,
        reason: 'Only one entry may be released by a malformed policy.');
    await Simulator.endSimulation();
  });
}

class _IssueQueueFixture {
  static const capacity = 3;
  static const operandCount = 2;
  static const tagWidth = 3;
  static const ageWidth = 4;

  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  late final ReadyAndValidInterface<ReservationStationEntry<Logic, Logic>>
      dispatch;
  late final List<ReadyAndValidInterface<WakeupEvent<Logic>>> wakeups;
  late final ReadyAndValidInterface<WakeupInvalidation> invalidation;
  late final ReadyAndValidInterface<TagCancel> cancel;
  final structuralReady = Logic(width: capacity);
  late final ReadyAndValidInterface<ReservationStationEntry<Logic, Logic>>
      issue;
  late final ReadyValidIssueQueue<Logic, Logic> queue;

  _IssueQueueFixture(
      {IssueSelectionGenerator selectionGenerator = oldestMatrixIssueSelection,
      String? selectionName}) {
    dispatch = ReadyAndValidInterface(_entry('dispatch'));
    wakeups = List.generate(
        2,
        (lane) => ReadyAndValidInterface(WakeupEvent(
            Logic(name: 'wakeupData$lane', width: 8),
            tagWidth: tagWidth)));
    invalidation =
        ReadyAndValidInterface(WakeupInvalidation(tagWidth: tagWidth));
    cancel = ReadyAndValidInterface(TagCancel(tagWidth: tagWidth));
    issue = ReadyAndValidInterface(_entry('issue'));
    queue = ReadyValidIssueQueue(
        clk: clk,
        reset: reset,
        dispatch: dispatch,
        wakeups: wakeups,
        invalidation: invalidation,
        cancel: cancel,
        structuralReady: structuralReady,
        issue: issue,
        capacity: capacity,
        selectionGenerator: selectionGenerator,
        selectionName: selectionName);
  }

  static ReservationStationEntry<Logic, Logic> _entry(String name) =>
      ReservationStationEntry(
        Logic(name: '${name}Operation', width: 8),
        operands: List.generate(
            operandCount,
            (index) => DependencyOperand(
                Logic(name: '${name}Operand$index', width: 8),
                tagWidth: tagWidth)),
        tagWidth: tagWidth,
        ageWidth: ageWidth,
        name: '${name}Entry',
      );

  Future<void> buildAndReset() async {
    await queue.build();
    unawaited(Simulator.run());
    reset.inject(1);
    dispatch.valid.inject(0);
    dispatch.data.operation.inject(0);
    dispatch.data.destinationTag.inject(0);
    dispatch.data.destinationValid.inject(0);
    dispatch.data.age.inject(0);
    for (final operand in dispatch.data.operands) {
      operand.data.inject(0);
      operand.tag.inject(0);
      operand.ready.inject(0);
      operand.speculative.inject(0);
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
    structuralReady.inject(0x7);
    issue.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
  }

  void dispatchEntry({
    required int operation,
    required int destinationTag,
    required int age,
    required List<int> operandTags,
    required List<bool> operandReady,
    bool destinationValid = true,
    List<bool>? speculativeOperands,
  }) {
    dispatch.valid.inject(1);
    dispatch.data.operation.inject(operation);
    dispatch.data.destinationTag.inject(destinationTag);
    dispatch.data.destinationValid.inject(destinationValid ? 1 : 0);
    dispatch.data.age.inject(age);
    for (var index = 0; index < operandCount; index++) {
      dispatch.data.operands[index].data.inject(0);
      dispatch.data.operands[index].tag.inject(operandTags[index]);
      dispatch.data.operands[index].ready.inject(operandReady[index] ? 1 : 0);
      dispatch.data.operands[index].speculative
          .inject(speculativeOperands?[index] ?? false ? 1 : 0);
    }
  }

  void offerWakeup(int lane, {required int tag, required int data}) {
    wakeups[lane].valid.inject(1);
    wakeups[lane].data.tag.inject(tag);
    wakeups[lane].data.data.inject(data);
    wakeups[lane].data.speculative.inject(0);
  }
}
