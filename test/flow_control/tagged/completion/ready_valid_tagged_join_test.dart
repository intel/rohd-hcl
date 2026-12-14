// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_tagged_join_test.dart
// Checks tagged rendezvous, retained offers, and cancellation in a hierarchy.
//
// 2026 December 3
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

class _JoinHarness extends Module {
  _JoinHarness({required int capacity, required int tagWidth}) {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final reserve =
        ValidThenReadyInterface(Logic(name: 'reserve_tag', width: tagWidth));
    reserve.valid <= addInput('reserveValid', Logic());
    reserve.data <=
        addInput('reserveTag', Logic(width: tagWidth), width: tagWidth);
    final first = ReadyAndValidInterface(
        Tagged(Frame(Logic(name: 'left', width: 8)), tagWidth: tagWidth));
    first.valid <= addInput('firstValid', Logic());
    first.data.tag <=
        addInput('firstTag', Logic(width: tagWidth), width: tagWidth);
    first.data.data.data <= addInput('firstData', Logic(width: 8), width: 8);
    first.data.data.last <= addInput('firstLast', Logic());
    final second = ReadyAndValidInterface(
        Tagged(Logic(name: 'right', width: 8), tagWidth: tagWidth));
    second.valid <= addInput('secondValid', Logic());
    second.data.tag <=
        addInput('secondTag', Logic(width: tagWidth), width: tagWidth);
    second.data.data <= addInput('secondData', Logic(width: 8), width: 8);
    final cancel = ReadyAndValidInterface(TagCancel(tagWidth: tagWidth));
    cancel.valid <= addInput('cancelValid', Logic());
    cancel.data.tag <=
        addInput('cancelTag', Logic(width: tagWidth), width: tagWidth);
    cancel.data.reason <= Const(0);
    final result = ValidThenReadyInterface(Tagged(
        JoinedPayload(Frame(Logic(name: 'left', width: 8)),
            Logic(name: 'right', width: 8)),
        tagWidth: tagWidth));
    result.ready <= addInput('take', Logic()) & result.valid;
    final join = ReadyValidTaggedJoin(
        clk: clk,
        reset: reset,
        reserve: reserve,
        first: first,
        second: second,
        downstream: result,
        cancel: cancel,
        capacity: capacity);

    addOutput('reserveReady') <= reserve.ready;
    addOutput('firstReady') <= first.ready;
    addOutput('secondReady') <= second.ready;
    addOutput('cancelReady') <= cancel.ready;
    addOutput('resultValid') <= result.valid;
    addOutput('resultTag', width: tagWidth) <= result.data.tag;
    addOutput('leftData', width: 8) <= result.data.data.first.data;
    addOutput('leftLast') <= result.data.data.first.last;
    addOutput('rightData', width: 8) <= result.data.data.second;
    addOutput('reserved', width: capacity) <= join.reservedTags;
    addOutput('invalidReservation') <= join.invalidReservation;
    addOutput('invalidFirst') <= join.invalidFirst;
    addOutput('invalidSecond') <= join.invalidSecond;
    addOutput('invalidCancel') <= join.invalidCancel;
    addOutput('cancelTooLate') <= join.cancelTooLate;
    addOutput('cancelApplied') <= join.cancelApplied;
  }
}

List<Vector> _cycle({
  bool reset = false,
  int? reserve,
  (int, int, int)? first,
  (int, int)? second,
  int? cancel,
  bool take = false,
  Map<String, int> before = const {},
  Map<String, int> after = const {},
}) =>
    [
      Vector({
        'clk': 0,
        'reset': reset ? 1 : 0,
        'reserveValid': reserve == null ? 0 : 1,
        'reserveTag': reserve ?? 0,
        'firstValid': first == null ? 0 : 1,
        'firstTag': first?.$1 ?? 0,
        'firstData': first?.$2 ?? 0,
        'firstLast': first?.$3 ?? 0,
        'secondValid': second == null ? 0 : 1,
        'secondTag': second?.$1 ?? 0,
        'secondData': second?.$2 ?? 0,
        'cancelValid': cancel == null ? 0 : 1,
        'cancelTag': cancel ?? 0,
        'take': take ? 1 : 0,
      }, before),
      Vector({'clk': 1}, after),
    ];

Future<void> _check(_JoinHarness dut, List<Vector> vectors) async {
  await dut.build();
  await SimCompare.checkFunctionalVector(dut, vectors);
  checkIverilogVector(dut, vectors);
}

void main() {
  tearDown(Simulator.reset);

  test('crossed arrivals match by tag and cannot displace a stalled result',
      () async {
    const pair2 = {
      'resultValid': 1,
      'resultTag': 2,
      'leftData': 0x21,
      'leftLast': 1,
      'rightData': 0x82,
    };
    const pair0 = {
      'resultValid': 1,
      'resultTag': 0,
      'leftData': 0x10,
      'leftLast': 0,
      'rightData': 0x80,
    };
    await _check(_JoinHarness(capacity: 3, tagWidth: 3), [
      ..._cycle(reset: true, after: {'reserved': 0, 'resultValid': 0}),
      ..._cycle(reserve: 0, before: {'reserveReady': 1}),
      ..._cycle(
          reserve: 2,
          first: (0, 0x10, 0),
          before: {'reserveReady': 1, 'firstReady': 1},
          after: {'reserved': 5, 'resultValid': 0}),
      ..._cycle(first: (2, 0x21, 1), second: (2, 0x82), after: pair2),
      ..._cycle(
          reserve: 1,
          second: (0, 0x80),
          before: {...pair2, 'reserveReady': 1},
          after: {...pair2, 'reserved': 7}),
      ..._cycle(
          reserve: 2,
          first: (2, 0xff, 0),
          second: (4, 0xff),
          cancel: 2,
          before: {
            ...pair2,
            'reserveReady': 0,
            'firstReady': 1,
            'secondReady': 1,
            'invalidFirst': 1,
            'invalidSecond': 1,
            'cancelReady': 1,
            'cancelTooLate': 1,
            'cancelApplied': 0,
          },
          after: pair2),
      ..._cycle(
          reserve: 2,
          cancel: 1,
          take: true,
          before: {...pair2, 'reserveReady': 0, 'cancelApplied': 1},
          after: {...pair0, 'reserved': 1}),
      ..._cycle(
          reserve: 2,
          take: true,
          before: {...pair0, 'reserveReady': 1},
          after: {'reserved': 4, 'resultValid': 0}),
    ]);
  });

  test('cancel and reset clear partial state before a tag is reused', () async {
    await _check(_JoinHarness(capacity: 1, tagWidth: 1), [
      ..._cycle(reset: true),
      ..._cycle(
          reserve: 1, before: {'reserveReady': 0, 'invalidReservation': 1}),
      ..._cycle(
          reserve: 0,
          second: (0, 0x31),
          before: {'reserveReady': 1, 'invalidSecond': 1}),
      ..._cycle(first: (0, 0x42, 0), after: {'resultValid': 0}),
      ..._cycle(
          second: (0, 0x53),
          cancel: 0,
          before: {'cancelApplied': 1, 'secondReady': 1, 'invalidSecond': 0},
          after: {'reserved': 0, 'resultValid': 0}),
      ..._cycle(
          cancel: 0,
          first: (0, 0x64, 1),
          before: {'invalidCancel': 1, 'invalidFirst': 1}),
      ..._cycle(reserve: 0, before: {'reserveReady': 1}),
      ..._cycle(second: (0, 0x75), after: {'resultValid': 0}),
      ..._cycle(reset: true, after: {'resultValid': 0, 'reserved': 0}),
      ..._cycle(reserve: 0, before: {'reserveReady': 1}),
      ..._cycle(first: (0, 0x86, 1), after: {'resultValid': 0}),
      ..._cycle(second: (0, 0x97)),
      ..._cycle(take: true, before: {
        'resultValid': 1,
        'resultTag': 0,
        'leftData': 0x86,
        'leftLast': 1,
        'rightData': 0x97,
      }, after: {
        'resultValid': 0,
        'reserved': 0
      }),
    ]);
  });

  test('rejects different declared operand schemas of the same width', () {
    final first = ReadyAndValidInterface(
        Tagged<Logic>(Frame(Logic(name: 'part', width: 4)), tagWidth: 1));
    final second = ReadyAndValidInterface(Tagged(Logic(), tagWidth: 1));
    final result = IrrevocableReadyValidInterface(Tagged(
        JoinedPayload<Logic, Logic>(
            Tagged(Logic(name: 'part', width: 4), tagWidth: 1), Logic()),
        tagWidth: 1));
    expect(
        () => ReadyValidTaggedJoin(
            clk: Logic(),
            reset: Logic(),
            reserve: ReadyAndValidInterface(Logic()),
            first: first,
            second: second,
            downstream: result,
            capacity: 2),
        throwsArgumentError);
  });
}
