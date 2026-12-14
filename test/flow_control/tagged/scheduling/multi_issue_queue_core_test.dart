// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_issue_queue_core_test.dart
// Tests direct and ready/valid multi-issue queue actions and offers.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

const _capacity = 2;
const _tagWidth = 2;

class _Format extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;

  _Format(this.payloadShapeMetadata, {super.name}) : super(width: 4);

  @override
  _Format clone({String? name}) =>
      _Format(payloadShapeMetadata, name: name ?? this.name);
}

ReservationStationEntry<Logic, Logic> _entry(String name, {Logic? operation}) =>
    ReservationStationEntry(operation ?? Logic(name: 'operation', width: 4),
        operands: [
          DependencyOperand(Logic(name: 'value', width: 4),
              tagWidth: _tagWidth, name: 'operand0')
        ],
        tagWidth: _tagWidth,
        ageWidth: 3,
        name: name);

CompactedLanes<ReservationStationEntry<Logic, Logic>> _bundle(
        {Logic Function()? operation}) =>
    CompactedLanes(
        TypedLogicArray<ReservationStationEntry<Logic, Logic>, LogicValue>(
            [2],
            ({name}) =>
                _entry(name ?? 'dispatchEntry', operation: operation?.call()),
            name: 'dispatchEntries'),
        countWidth: 2,
        name: 'dispatchBundle');

MultiIssueQueue<Logic, Logic> _core(
    {List<Logic>? wakeupValues,
    List<Logic>? structuralReady,
    IssueSelectionGenerator? selectionGenerator,
    String? selectionName}) {
  final values = wakeupValues ?? [Logic(width: 4)];
  return MultiIssueQueue(
    clk: Logic(),
    reset: Logic(),
    quiesce: Logic(),
    dispatch: Logic(),
    dispatchData: _bundle(),
    wakeups: [for (final _ in values) Logic()],
    wakeupData: [
      for (final value in values) WakeupEvent(value, tagWidth: _tagWidth)
    ],
    invalidate: Logic(),
    invalidationTag: Logic(width: _tagWidth),
    cancel: Logic(),
    cancelTag: Logic(width: _tagWidth),
    cancelSlots: Logic(),
    cancellationMask: Logic(width: _capacity),
    structuralReady: structuralReady ?? [Logic(width: _capacity)],
    issues: [Logic()],
    capacity: _capacity,
    selectionGenerator: selectionGenerator,
    selectionName: selectionName,
  );
}

ReadyValidMultiIssueQueue<Logic, Logic> _shell(
    {Logic Function()? dispatchOperation,
    List<Logic?> issueOperations = const [null],
    List<Logic>? structuralReady,
    IssueSelectionGenerator? selectionGenerator,
    String? selectionName}) {
  final issues = [
    for (final operation in issueOperations)
      ReadyAndValidInterface(_entry('issueEntry', operation: operation))
  ];
  return ReadyValidMultiIssueQueue(
    clk: Logic(),
    reset: Logic(),
    quiesce: Logic(),
    dispatch:
        IrrevocableReadyValidInterface(_bundle(operation: dispatchOperation)),
    wakeups: [
      ReadyAndValidInterface(WakeupEvent(Logic(width: 4), tagWidth: _tagWidth))
    ],
    invalidation:
        ReadyAndValidInterface(WakeupInvalidation(tagWidth: _tagWidth)),
    cancel: ReadyAndValidInterface(TagCancel(tagWidth: _tagWidth)),
    cancellationMask: ReadyAndValidInterface(Logic(width: _capacity)),
    structuralReady:
        structuralReady ?? [for (final _ in issues) Logic(width: _capacity)],
    issues: issues,
    capacity: _capacity,
    selectionGenerator: selectionGenerator,
    selectionName: selectionName,
  );
}

class _QueueHarness extends Module {
  _QueueHarness({required bool readyValid}) {
    Logic bit(String name) => addInput(name, Logic());
    Logic bits(String name, int width) =>
        addInput(name, Logic(width: width), width: width);

    final clk = bit('clk');
    final reset = bit('reset');
    final quiesce = bit('quiesce');
    final dispatch = bit('dispatch');
    final wakeup = bit('wakeup');
    final invalidate = bit('invalidate');
    final invalidationTag = bits('invalidationTag', _tagWidth);
    final cancel = bit('cancel');
    final cancelTag = bits('cancelTag', _tagWidth);
    final cancelSlots = bit('cancelSlots');
    final cancellationMask = bits('cancellationMask', _capacity);
    final issues = [bit('issue0'), bit('issue1')];
    final structuralReady = List.generate(
        issues.length, (_) => Const(-1, width: _capacity),
        growable: false);

    final sourceTag = bits('sourceTag', _tagWidth);
    final lanes = _bundle();
    lanes.validCount <= bits('count', 2);
    lanes.consumedMask <= Const(0, width: 2);
    for (var lane = 0; lane < lanes.laneCount; lane++) {
      final entry = lanes.lanes.arrayElements[lane];
      entry.operation <= bits('op$lane', 4);
      entry.destinationTag <= bits('tag$lane', _tagWidth);
      entry.destinationValid <= Const(1);
      entry.age <= Const(0, width: 3);
      entry.operands.single.data <= Const(0, width: 4);
      entry.operands.single.tag <= sourceTag;
      entry.operands.single.ready <= bit('sourceReady$lane');
      entry.operands.single.speculative <= Const(0);
    }
    final event = WakeupEvent(Logic(name: 'wakeupValue', width: 4),
        tagWidth: _tagWidth, name: 'wakeupEvent');
    event.data <= bits('wakeupValue', 4);
    event.tag <= bits('wakeupTag', _tagWidth);
    event.speculative <= bit('wakeupSpeculative');

    final Module queue;
    final Logic canDispatch;
    final List<Logic> issueValid;
    final List<ReservationStationEntry<Logic, Logic>> offers;
    if (readyValid) {
      final dispatchChannel = IrrevocableReadyValidInterface(lanes)
        ..valid.gets(dispatch);
      final wakeupChannel = ReadyAndValidInterface(event)..valid.gets(wakeup);
      final invalidationChannel =
          ReadyAndValidInterface(WakeupInvalidation(tagWidth: _tagWidth))
            ..valid.gets(invalidate);
      invalidationChannel.data.tag <= invalidationTag;
      final cancelChannel =
          ReadyAndValidInterface(TagCancel(tagWidth: _tagWidth))
            ..valid.gets(cancel);
      cancelChannel.data.tag <= cancelTag;
      cancelChannel.data.reason <= Const(0);
      final maskChannel = ReadyAndValidInterface(cancellationMask)
        ..valid.gets(cancelSlots);
      final issueChannels = [
        for (var lane = 0; lane < issues.length; lane++)
          ReadyAndValidInterface(_entry('issueEntry$lane'))
            ..ready.gets(issues[lane])
      ];
      queue = ReadyValidMultiIssueQueue(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        dispatch: dispatchChannel,
        wakeups: [wakeupChannel],
        invalidation: invalidationChannel,
        cancel: cancelChannel,
        cancellationMask: maskChannel,
        structuralReady: structuralReady,
        issues: issueChannels,
        capacity: _capacity,
      );
      canDispatch = dispatchChannel.ready;
      issueValid = [for (final channel in issueChannels) channel.valid];
      offers = [for (final channel in issueChannels) channel.data];
    } else {
      final core = MultiIssueQueue(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        dispatch: dispatch,
        dispatchData: lanes,
        wakeups: [wakeup],
        wakeupData: [event],
        invalidate: invalidate,
        invalidationTag: invalidationTag,
        cancel: cancel,
        cancelTag: cancelTag,
        cancelSlots: cancelSlots,
        cancellationMask: cancellationMask,
        structuralReady: structuralReady,
        issues: issues,
        capacity: _capacity,
      );
      queue = core;
      canDispatch = core.canDispatch;
      issueValid = core.issueValid;
      offers = core.issueEntries;
    }

    addOutput('canDispatch') <= canDispatch;
    for (var lane = 0; lane < issues.length; lane++) {
      addOutput('issueValid$lane') <= issueValid[lane];
      addOutput('issueOp$lane', width: 4) <= offers[lane].operation;
    }
    addOutput('issueValue0', width: 4) <= offers.first.operands.single.data;
    for (final name in [
      'occupiedEntries',
      'occupancy',
      'full',
      'duplicateDispatchTags',
      'cancelMiss',
      'invalidCancellationMask',
      'invalidDispatchCount',
    ]) {
      final status = queue.output(name);
      addOutput(name, width: status.width) <= status;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  for (final readyValid in [false, true]) {
    final boundary = readyValid ? 'ready/valid' : 'direct actions';
    test('$boundary dispatch, wake, cancel, and issue in age order', () async {
      final dut = _QueueHarness(readyValid: readyValid);
      await dut.build();
      final unknownOperation = LogicValue.ofString('1x0z');
      final vectors = [
        Vector({
          'clk': 0,
          'reset': 1,
          'quiesce': 0,
          'dispatch': 0,
          'count': 0,
          'op0': 0,
          'op1': 0,
          'tag0': 0,
          'tag1': 0,
          'sourceTag': 0,
          'sourceReady0': 0,
          'sourceReady1': 0,
          'wakeup': 0,
          'wakeupValue': 0,
          'wakeupTag': 0,
          'wakeupSpeculative': 0,
          'invalidate': 0,
          'invalidationTag': 0,
          'cancel': 0,
          'cancelTag': 0,
          'cancelSlots': 0,
          'cancellationMask': 0,
          'issue0': 0,
          'issue1': 0,
        }, {}),
        Vector({'clk': 1}, {'occupancy': 0, 'occupiedEntries': 0}),
        // An atomic bundle: lane 0 is ready, lane 1 waits for tag 0.
        Vector({
          'clk': 0,
          'reset': 0,
          'dispatch': 1,
          'count': 2,
          'op0': unknownOperation,
          'tag0': 1,
          'sourceReady0': 1,
          'op1': 0xb,
          'tag1': 2,
        }, {
          'canDispatch': 1,
          'issueValid0': 0
        }),
        Vector({
          'clk': 1
        }, {
          'occupancy': 2,
          'occupiedEntries': 3,
          'full': 1,
          'issueValid0': 1,
          'issueOp0': unknownOperation,
          'issueValid1': 0,
          'canDispatch': 0,
          'duplicateDispatchTags': 3,
        }),
        // A dispatch into a full queue and an issue without an offer are
        // both ignored.
        Vector({'clk': 0, 'count': 1, 'op0': 0xc, 'tag0': 3, 'issue1': 1},
            {'canDispatch': 0, 'duplicateDispatchTags': 0, 'issueValid1': 0}),
        Vector({'clk': 1},
            {'occupancy': 2, 'issueOp0': unknownOperation, 'issueValid1': 0}),
        // An issue on the same edge releases the slot that the dispatch
        // refills.
        Vector({'clk': 0, 'issue1': 0, 'issue0': 1},
            {'canDispatch': 1, 'full': 0}),
        Vector({
          'clk': 1
        }, {
          'occupancy': 2,
          'occupiedEntries': 3,
          'issueOp0': 0xc,
          'issueValid1': 0
        }),
        // A speculative wakeup readies the older entry, which then issues
        // ahead of the younger one.
        Vector({
          'clk': 0,
          'dispatch': 0,
          'issue0': 0,
          'wakeup': 1,
          'wakeupValue': 9,
          'wakeupSpeculative': 1,
        }, {
          'issueOp0': 0xc,
          'issueValid1': 0
        }),
        Vector({
          'clk': 1
        }, {
          'issueOp0': 0xb,
          'issueValue0': 9,
          'issueValid1': 1,
          'issueOp1': 0xc
        }),
        Vector({'clk': 0, 'wakeup': 0, 'invalidate': 1}, {'issueOp0': 0xb}),
        Vector({'clk': 1}, {'issueOp0': 0xc, 'issueValid1': 0}),
        Vector({
          'clk': 0,
          'invalidate': 0,
          'wakeup': 1,
          'wakeupValue': 5,
          'wakeupSpeculative': 0,
        }, {}),
        Vector(
            {'clk': 1}, {'issueOp0': 0xb, 'issueValue0': 5, 'issueOp1': 0xc}),
        // A tag cancellation withdraws its entry's offer at once and refuses
        // a dispatch that produces the canceled tag.
        Vector({
          'clk': 0,
          'wakeup': 0,
          'cancel': 1,
          'cancelTag': 2,
          'dispatch': 1,
          'op0': 0xd,
          'tag0': 2,
        }, {
          'issueValid0': 1,
          'issueOp0': 0xc,
          'issueValid1': 0,
          'cancelMiss': 0,
          'canDispatch': 0,
          'duplicateDispatchTags': 0,
        }),
        Vector({'clk': 1}, {'occupancy': 1, 'occupiedEntries': 1}),
        Vector({'clk': 0, 'dispatch': 0}, {'cancelMiss': 1}),
        Vector({'clk': 1}, {'occupancy': 1}),
        // A slot cancellation takes priority over an issue of that slot.
        Vector({
          'clk': 0,
          'cancel': 0,
          'cancelSlots': 1,
          'cancellationMask': 3,
          'issue0': 1,
        }, {
          'invalidCancellationMask': 2,
          'issueValid0': 0
        }),
        Vector({'clk': 1}, {'occupancy': 0}),
        Vector({
          'clk': 0,
          'cancelSlots': 0,
          'issue0': 0,
          'dispatch': 1,
          'count': 3,
          'tag0': 1,
        }, {
          'invalidDispatchCount': 1,
          'canDispatch': 0
        }),
        Vector({'clk': 1}, {'occupancy': 0}),
        // A wakeup reaches an operand dispatched on the same edge.
        Vector({
          'clk': 0,
          'count': 1,
          'op0': 0xe,
          'sourceReady0': 0,
          'wakeup': 1,
          'wakeupValue': 7,
        }, {
          'canDispatch': 1,
          'invalidDispatchCount': 0
        }),
        Vector({
          'clk': 1
        }, {
          'occupancy': 1,
          'issueValid0': 1,
          'issueOp0': 0xe,
          'issueValue0': 7
        }),
        Vector({'clk': 0, 'dispatch': 0, 'wakeup': 0, 'quiesce': 1},
            {'issueValid0': 0, 'canDispatch': 0}),
        Vector({'clk': 1}, {'occupancy': 1}),
      ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      checkIverilogVector(dut, vectors);
    });
  }

  test('rejects structural readiness that does not cover every slot', () {
    final narrow = [Logic()];
    expect(() => _core(structuralReady: narrow), throwsArgumentError);
    expect(() => _shell(structuralReady: narrow), throwsArgumentError);
  });

  test('custom selectors cannot take the default definition identity', () {
    Logic selectEligible(
            {required Logic eligible,
            required Logic olderThan,
            required List<Logic> ages,
            required String name}) =>
        eligible;

    for (final build in [_core, _shell]) {
      for (final name in [null, '', 'oldestMatrix']) {
        expect(
            () =>
                build(selectionGenerator: selectEligible, selectionName: name),
            throwsArgumentError);
      }
      expect(
          build(selectionGenerator: oldestMatrixIssueSelection).definitionName,
          build().definitionName);
      expect(
          build(
                  selectionGenerator: selectEligible,
                  selectionName: 'allEligible')
              .definitionName,
          isNot(build().definitionName));
    }
  });

  test('checks source schemas in the core and issue schemas in the shell',
      () async {
    expect(() => _core(wakeupValues: [_Format('a'), _Format('b')]),
        throwsArgumentError);
    expect(
        () => _shell(
            dispatchOperation: () => _Format('a'),
            issueOperations: [_Format('b')]),
        throwsArgumentError);

    // Each issue lane may declare its own format over a packed operation.
    final fanout = _shell(issueOperations: [_Format('a'), _Format('b')]);
    await fanout.build();
    checkIverilogVector(fanout, [], buildOnly: true);
  });
}
