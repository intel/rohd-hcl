// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_priority_mux_test.dart
// Exhaustively tests ready/valid priority-mux selection and backpressure.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Packet extends LogicStructure {
  Logic get source => elements[0];
  Logic get payload => elements[1];

  _Packet()
      : super(
            [Logic(name: 'source', width: 2), Logic(name: 'payload', width: 8)],
            name: 'packet');

  _Packet._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _Packet clone({String? name}) => _Packet._clone(this, name: name);
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('exhaustively selects the lowest valid input and routes ready',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final upstreams =
        List.generate(3, (_) => ReadyAndValidInterface<_Packet>(_Packet()));
    final downstream = ReadyAndValidInterface<_Packet>(_Packet());
    final mux = ReadyValidPriorityMux<_Packet>(
        upstreams: upstreams, downstream: downstream);
    await mux.build();
    expect(mux.inputs['upstream_0_packet'], isA<_Packet>());
    expect(mux.outputs['downstream_packet'], isA<_Packet>());
    unawaited(Simulator.run());

    for (var index = 0; index < upstreams.length; index++) {
      upstreams[index].data.source.inject(index);
      upstreams[index].data.payload.inject(0x10 + index);
    }

    for (var ready = 0; ready <= 1; ready++) {
      downstream.ready.inject(ready);
      for (var validMask = 0; validMask < 1 << upstreams.length; validMask++) {
        for (var index = 0; index < upstreams.length; index++) {
          upstreams[index].valid.inject((validMask >> index) & 1);
        }
        await clk.nextPosedge;

        final selected = validMask == 0
            ? null
            : List.generate(upstreams.length, (index) => index)
                .firstWhere((index) => (validMask >> index) & 1 == 1);
        expect(downstream.valid.previousValue,
            selected == null ? LogicValue.zero : LogicValue.one,
            reason: 'validMask=$validMask ready=$ready');
        expect(
            mux.grant.previousValue,
            LogicValue.ofInt(
                selected == null ? 0 : 1 << selected, upstreams.length),
            reason: 'grant validMask=$validMask ready=$ready');
        if (selected != null) {
          expect(downstream.data.source.previousValue,
              LogicValue.ofInt(selected, 2));
          expect(downstream.data.payload.previousValue,
              LogicValue.ofInt(0x10 + selected, 8));
        }
        for (var index = 0; index < upstreams.length; index++) {
          expect(
              upstreams[index].ready.previousValue,
              index == selected && ready == 1
                  ? LogicValue.one
                  : LogicValue.zero,
              reason: 'ready input=$index validMask=$validMask ready=$ready');
        }
      }
    }

    expect(mux.downstream.contract, ReadyValidContract.readyAndValid);
    await Simulator.endSimulation();
  });

  test('rejects an empty upstream list', () {
    expect(
        () => ReadyValidPriorityMux<Logic>(
            upstreams: [],
            downstream: ReadyValidInterface<Logic>(Logic(width: 8))),
        throwsArgumentError);
  });
}
