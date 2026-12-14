// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// issue_queue_compatibility_test.dart
// Tests for issue queue compatibility.
//
// 2026 October 9
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

void main() {
  tearDown(Simulator.reset);
  for (final multi in [false, true]) {
    for (final model in multi ? [false, true] : [false]) {
      for (final capacity in [1, 2, 3, 4]) {
        // Exercise occupancy, stalled selection, cancellation, replacement,
        // and load/wakeup/invalidation precedence across a real module boundary.
        test('nested issue contract C$capacity multi=$multi model=$model',
            () async {
          final dut = _IssueHarness(capacity, multi: multi, model: model);
          await dut.build();
          final inputs = <String, int>{
            'reset': 1,
            'dispatchValid': 0,
            'dispatchOperation': 0,
            'dispatchTag': 0,
            'operandReady': 1,
            'issueReady': 0,
            'structuralReady': (1 << capacity) - 1,
            'cancelValid': 0,
            'cancelTag': 0,
            'wakeupValid': 0,
            'wakeupValue': 0,
            'wakeupSpeculative': 0,
            'invalidationValid': 0,
          };
          final vectors = <Vector>[];
          void cycle(Map<String, int> changes,
              {Map<String, int> before = const {},
              Map<String, int> after = const {}}) {
            inputs.addAll(changes);
            vectors
              ..add(Vector({'clk': 0, ...inputs}, before))
              ..add(Vector({'clk': 1}, after));
          }

          cycle({}, after: {
            'occupancy': 0,
            'issueValid': 0,
            'dispatchReady': 1,
            'wakeupReady': 1,
            'invalidationReady': 1,
            'cancelReady': 1,
          });
          for (var index = 0; index < capacity; index++) {
            cycle({
              'reset': 0,
              'dispatchValid': 1,
              'dispatchOperation': 0x10 + index,
              'dispatchTag': index,
            }, before: {
              'dispatchReady': 1,
              'occupancy': index,
              'issueValid': index == 0 ? 0 : 1,
            }, after: {
              'occupancy': index + 1,
              'issueValid': 1,
              'issueTag': 0,
              'issueOperation': 0x10,
            });
          }
          cycle({
            'dispatchValid': 0
          }, after: {
            'full': 1,
            'occupancy': capacity,
            'issueValid': 1,
          });
          cycle({'structuralReady': 0},
              before: {'issueValid': 0}, after: {'occupancy': capacity});
          cycle({
            'structuralReady': (1 << capacity) - 1,
            'cancelValid': 1,
            'cancelTag': 7,
          }, before: {
            'cancelMiss': 1,
            'issueValid': multi ? 1 : 0,
          }, after: {
            'occupancy': capacity,
            'issueValid': multi ? 1 : 0,
          });
          cycle({'cancelValid': 0}, after: {'issueValid': 1});
          cycle({
            'dispatchValid': 1,
            'dispatchTag': 0,
            'dispatchOperation': 0x80,
            'issueReady': 1,
          }, before: {
            'dispatchReady': 1,
            'issueValid': 1,
            'issueOperation': 0x10,
          }, after: {
            'occupancy': capacity,
            'issueOperation': capacity == 1 ? 0x80 : 0x11,
          });
          cycle({
            'dispatchValid': 0,
            'issueReady': 0,
            'cancelValid': 1,
            'cancelTag': 0,
          }, before: {
            'issueValid': multi && capacity > 1 ? 1 : 0,
          }, after: {
            'occupancy': capacity - 1,
          });
          for (var index = 1; index < capacity; index++) {
            cycle({
              'cancelValid': 0,
              'issueReady': 1
            }, before: {
              'issueValid': 1,
              'issueTag': index,
              'issueOperation': 0x10 + index,
            }, after: {
              'occupancy': capacity - index - 1,
            });
          }
          cycle({
            'cancelValid': 0,
            'issueReady': 0,
            'dispatchValid': 1,
            'dispatchTag': 4,
            'dispatchOperation': 0x90,
            'operandReady': 0,
            'wakeupValid': 1,
            'wakeupValue': 0x42,
            'wakeupSpeculative': 1,
          }, before: {
            'dispatchReady': 1,
            'issueValid': 0,
          }, after: {
            'occupancy': 1,
            'issueValid': 1,
            'issueOperandReady': 1,
            'issueOperandValue': 0x42,
            'issueOperandSpeculative': 1,
          });
          cycle({
            'dispatchValid': 0,
            'wakeupValid': 0,
            'invalidationValid': 1,
          }, before: {
            'issueValid': 1,
          }, after: {
            'issueValid': 0,
            'occupancy': 1,
          });
          cycle({
            'wakeupValid': 1,
            'wakeupValue': 0x66,
            'wakeupSpeculative': 0,
          }, before: {
            'issueValid': 0,
          }, after: {
            'issueValid': 1,
            'issueOperandValue': 0x66,
            'issueOperandSpeculative': 0,
          });
          cycle({
            'wakeupValid': 0
          }, after: {
            'issueValid': 1,
            'issueOperandValue': 0x66,
            'issueOperandSpeculative': 0,
          });
          cycle({'issueReady': 1, 'invalidationValid': 0},
              before: {'issueValid': 1},
              after: {'occupancy': 0, 'issueValid': 0});
          await SimCompare.checkFunctionalVector(dut, vectors);
          if (!model) {
            checkIverilogVector(dut, vectors);
          }
        });
      }
    }
  }
}

class _IssueHarness extends Module {
  _IssueHarness(int capacity, {required bool multi, required bool model}) {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final incoming = ReservationStationEntry(
      Logic(name: 'operation', width: 8),
      operands: [
        DependencyOperand(Logic(name: 'value', width: 8), tagWidth: 3),
      ],
      tagWidth: 3,
      ageWidth: 4,
      name: 'incoming',
    );
    incoming.operation <=
        addInput('dispatchOperation', Logic(width: 8), width: 8);
    incoming.destinationTag <=
        addInput('dispatchTag', Logic(width: 3), width: 3);
    incoming.destinationValid <= Const(1);
    incoming.age <= incoming.destinationTag.zeroExtend(4);
    incoming.operands.single.tag <= Const(5, width: 3);
    incoming.operands.single.ready <= addInput('operandReady', Logic());
    incoming.operands.single.speculative <= Const(0);
    incoming.operands.single.data <= Const(0, width: 8);
    final dispatchValid = addInput('dispatchValid', Logic());
    final structuralReady =
        addInput('structuralReady', Logic(width: capacity), width: capacity);
    final issue = ReadyAndValidInterface(incoming.clone(name: 'issued'));
    issue.ready <= addInput('issueReady', Logic());
    final wakeup =
        ReadyAndValidInterface(WakeupEvent(Logic(width: 8), tagWidth: 3));
    wakeup.valid <= addInput('wakeupValid', Logic());
    wakeup.data.tag <= Const(5, width: 3);
    wakeup.data.data <= addInput('wakeupValue', Logic(width: 8), width: 8);
    wakeup.data.speculative <= addInput('wakeupSpeculative', Logic());
    final invalidation =
        ReadyAndValidInterface(WakeupInvalidation(tagWidth: 3));
    invalidation.valid <= addInput('invalidationValid', Logic());
    invalidation.data.tag <= Const(5, width: 3);
    final cancel = ReadyAndValidInterface(TagCancel(tagWidth: 3));
    cancel.valid <= addInput('cancelValid', Logic());
    cancel.data.tag <= addInput('cancelTag', Logic(width: 3), width: 3);
    cancel.data.reason <= Const(0, width: cancel.data.reason.width);
    final Module queue;
    if (multi) {
      final dispatch = IrrevocableReadyValidInterface(CompactedLanes(
          TypedLogicArray<ReservationStationEntry<Logic, Logic>, LogicValue>(
              [1], incoming.clone,
              name: 'dispatchEntries'),
          countWidth: 1,
          name: 'dispatchBundle'));
      dispatch.valid <= dispatchValid;
      dispatch.data.lanes.arrayElements.single <= incoming;
      dispatch.data.validCount <= Const(1);
      dispatch.data.consumedMask <= Const(1);
      final cancellationMask = ReadyAndValidInterface(Logic(width: capacity));
      cancellationMask.valid <= Const(0);
      cancellationMask.data <= Const(0, width: capacity);
      queue = ReadyValidMultiIssueQueue(
          clk: clk,
          reset: reset,
          quiesce: Const(0),
          dispatch: dispatch,
          wakeups: [wakeup],
          invalidation: invalidation,
          cancel: cancel,
          cancellationMask: cancellationMask,
          structuralReady: [structuralReady],
          issues: [issue],
          capacity: capacity,
          storageImplementation: model ? registerFileModelFunctor : null);
      addOutput('dispatchReady') <= dispatch.ready;
    } else {
      final dispatch = ReadyAndValidInterface(incoming.clone());
      dispatch.valid <= dispatchValid;
      dispatch.data <= incoming;
      queue = ReadyValidIssueQueue(
          clk: clk,
          reset: reset,
          dispatch: dispatch,
          wakeups: [wakeup],
          invalidation: invalidation,
          cancel: cancel,
          structuralReady: structuralReady,
          issue: issue,
          capacity: capacity);
      addOutput('dispatchReady') <= dispatch.ready;
    }
    for (final port in ['occupancy', 'full', 'cancelMiss']) {
      addOutput(port, width: queue.output(port).width) <= queue.output(port);
    }
    addOutput('wakeupReady') <= wakeup.ready;
    addOutput('invalidationReady') <= invalidation.ready;
    addOutput('cancelReady') <= cancel.ready;
    addOutput('issueValid') <= issue.valid;
    addOutput('issueTag', width: 3) <= issue.data.destinationTag;
    addOutput('issueOperation', width: 8) <= issue.data.operation;
    addOutput('issueOperandReady') <= issue.data.operands.single.ready;
    addOutput('issueOperandValue', width: 8) <= issue.data.operands.single.data;
    addOutput('issueOperandSpeculative') <=
        issue.data.operands.single.speculative;
  }
}
