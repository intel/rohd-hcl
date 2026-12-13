// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_join_test.dart
// Tests typed two-input ready/valid rendezvous behavior.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _FirstPayload extends LogicStructure {
  Logic get payload => elements[0];

  _FirstPayload()
      : super([Logic(name: 'value', width: 8)], name: 'first_payload');

  _FirstPayload._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _FirstPayload clone({String? name}) => _FirstPayload._clone(this, name: name);
}

class _SecondPayload extends LogicStructure {
  Logic get tag => elements[0];

  _SecondPayload()
      : super([Logic(name: 'tag', width: 4)], name: 'second_payload');

  _SecondPayload._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _SecondPayload clone({String? name}) =>
      _SecondPayload._clone(this, name: name);
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('retains skewed typed inputs until the joined output is accepted',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final first = ReadyValidInterface<_FirstPayload>(_FirstPayload());
    final second = ReadyValidInterface<_SecondPayload>(_SecondPayload());
    final downstream =
        ReadyValidInterface<JoinedPayload<_FirstPayload, _SecondPayload>>(
            JoinedPayload<_FirstPayload, _SecondPayload>(
                _FirstPayload(), _SecondPayload()));
    final join = ReadyValidJoin<_FirstPayload, _SecondPayload>(
        clk: clk,
        reset: reset,
        first: first,
        second: second,
        downstream: downstream);
    await join.build();
    expect(join.inputs['first_first_payload'], isA<_FirstPayload>());
    expect(join.inputs['second_second_payload'], isA<_SecondPayload>());
    expect(join.outputs['downstream_join_payload'],
        isA<JoinedPayload<_FirstPayload, _SecondPayload>>());
    unawaited(Simulator.run());

    reset.inject(1);
    first.valid.inject(0);
    second.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    first.valid.inject(1);
    first.data.payload.inject(0x5a);
    await clk.nextPosedge;
    expect(first.ready.previousValue, LogicValue.one);
    expect(join.firstOccupied.value, LogicValue.one);
    expect(join.secondOccupied.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.zero);

    first.valid.inject(0);
    second.valid.inject(1);
    second.data.tag.inject(0xc);
    await clk.nextPosedge;
    expect(second.ready.previousValue, LogicValue.one);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.first.payload.value, LogicValue.ofInt(0x5a, 8));
    expect(downstream.data.second.tag.value, LogicValue.ofInt(0xc, 4));
    expect(first.ready.value, LogicValue.zero);
    expect(second.ready.value, LogicValue.zero);

    second.valid.inject(0);
    await clk.nextPosedge;
    expect(downstream.valid.previousValue, LogicValue.one);
    expect(
        downstream.data.first.payload.previousValue, LogicValue.ofInt(0x5a, 8));
    expect(downstream.data.second.tag.previousValue, LogicValue.ofInt(0xc, 4));

    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.valid.previousValue, LogicValue.one);
    expect(downstream.valid.value, LogicValue.zero);
    expect(first.ready.value, LogicValue.one);
    expect(second.ready.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('reset discards a partial rendezvous', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final first = ReadyValidInterface<Logic>(Logic(width: 8, name: 'first'));
    final second = ReadyValidInterface<Logic>(Logic(width: 8, name: 'second'));
    final downstream = ReadyValidInterface<JoinedPayload<Logic, Logic>>(
        JoinedPayload<Logic, Logic>(
            Logic(width: 8, name: 'first'), Logic(width: 8, name: 'second')));
    final join = ReadyValidJoin<Logic, Logic>(
        clk: clk,
        reset: reset,
        first: first,
        second: second,
        downstream: downstream);
    await join.build();
    unawaited(Simulator.run());

    reset.inject(1);
    first.valid.inject(0);
    second.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    first.valid.inject(1);
    first.data.inject(0x11);
    await clk.nextPosedge;
    expect(join.firstOccupied.value, LogicValue.one);

    first.valid.inject(0);
    reset.inject(1);
    await clk.nextPosedge;
    expect(join.firstOccupied.value, LogicValue.zero);
    expect(join.secondOccupied.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('external admission controls may defer either empty input', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final firstAdmission = Logic();
    final secondAdmission = Logic();
    final first = ReadyValidInterface<Logic>(Logic(width: 8, name: 'first'));
    final second = ReadyValidInterface<Logic>(Logic(width: 8, name: 'second'));
    final downstream = ReadyValidInterface<JoinedPayload<Logic, Logic>>(
        JoinedPayload<Logic, Logic>(
            Logic(width: 8, name: 'first'), Logic(width: 8, name: 'second')));
    final join = ReadyValidJoin<Logic, Logic>(
        clk: clk,
        reset: reset,
        first: first,
        second: second,
        downstream: downstream,
        firstAdmission: firstAdmission,
        secondAdmission: secondAdmission);
    await join.build();
    unawaited(Simulator.run());

    reset.inject(1);
    first.valid.inject(0);
    second.valid.inject(0);
    firstAdmission.inject(0);
    secondAdmission.inject(1);
    await clk.nextPosedge;
    reset.inject(0);
    first.valid.inject(1);
    first.data.inject(0x77);
    await clk.nextPosedge;
    expect(first.ready.previousValue, LogicValue.zero);
    expect(join.firstOccupied.value, LogicValue.zero);

    firstAdmission.inject(1);
    await clk.nextPosedge;
    expect(first.ready.previousValue, LogicValue.one);
    expect(join.firstOccupied.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('captures simultaneous inputs and releases slots after output transfer',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final first = ReadyValidInterface<Logic>(Logic(width: 8, name: 'first'));
    final second = ReadyValidInterface<Logic>(Logic(width: 8, name: 'second'));
    final downstream = ReadyValidInterface<JoinedPayload<Logic, Logic>>(
        JoinedPayload<Logic, Logic>(
            Logic(width: 8, name: 'first'), Logic(width: 8, name: 'second')));
    final join = ReadyValidJoin<Logic, Logic>(
        clk: clk,
        reset: reset,
        first: first,
        second: second,
        downstream: downstream);
    await join.build();
    unawaited(Simulator.run());

    reset.inject(1);
    first.valid.inject(0);
    second.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    first.valid.inject(1);
    first.data.inject(0x21);
    second.valid.inject(1);
    second.data.inject(0x43);
    await clk.nextPosedge;
    expect(first.ready.previousValue, LogicValue.one);
    expect(second.ready.previousValue, LogicValue.one);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.first.value, LogicValue.ofInt(0x21, 8));
    expect(downstream.data.second.value, LogicValue.ofInt(0x43, 8));

    first.data.inject(0x65);
    second.data.inject(0x87);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.valid.previousValue, LogicValue.one);
    expect(first.ready.previousValue, LogicValue.zero);
    expect(second.ready.previousValue, LogicValue.zero);
    expect(join.firstOccupied.value, LogicValue.zero);
    expect(join.secondOccupied.value, LogicValue.zero);

    await clk.nextPosedge;
    expect(first.ready.previousValue, LogicValue.one);
    expect(second.ready.previousValue, LogicValue.one);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.first.value, LogicValue.ofInt(0x65, 8));
    expect(downstream.data.second.value, LogicValue.ofInt(0x87, 8));
    await Simulator.endSimulation();
  });
}
