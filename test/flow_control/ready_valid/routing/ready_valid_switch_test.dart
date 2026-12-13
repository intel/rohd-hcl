// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_switch_test.dart
// Tests multi-input, multi-output ready/valid switching.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Routed extends LogicStructure {
  Logic get data => elements[0];

  Logic get tag => elements[1];

  _Routed({String? name})
      : super([
          Logic(name: 'data', width: 8),
          Logic(name: 'tag', width: 2),
        ], name: name ?? 'routed');

  @override
  _Routed clone({String? name}) => _Routed(name: name);
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test(
    'single-output shell retains its grant callback and diagnoses misses',
    () async {
      final sources = [
        for (var input = 0; input < 2; input++)
          ReadyAndValidInterface(Logic(width: 8, name: 'word')),
      ];
      final sink = ReadyAndValidInterface(Logic(width: 8, name: 'word'));
      final dut = ReadyValidSwitch<Logic>(
        clk: Logic(),
        reset: Logic(),
        upstreams: sources,
        downstreams: [sink],
        destinationGenerator: (payload) => payload[7],
        grantGenerator: ({
          required requests,
          required transferReady,
          required clk,
          required reset,
          required name,
        }) =>
            [requests[0] & ~requests[1], requests[1]],
      );
      await dut.build();

      sources[0].valid.put(1);
      sources[0].data.put(0x12);
      sources[1].valid.put(1);
      sources[1].data.put(0x34);
      sink.ready.put(1);
      expect(dut.grant.value.toInt(), 2);
      expect(sink.data.value.toInt(), 0x34);
      expect(sources[0].ready.value, LogicValue.zero);
      expect(sources[1].ready.value, LogicValue.one);

      sources[1].data.put(0xb4);
      expect(dut.invalidRoute.value.toInt(), 2);
      expect(dut.grant.value.toInt(), 1);
      expect(sink.data.value.toInt(), 0x12);
      expect(sources[1].ready.value, LogicValue.zero);
    },
  );

  test(
    'routes concurrently and arbitrates collisions on accepted transfers',
    () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final upstreams = List.generate(
        3,
        (_) => ReadyAndValidInterface<_Routed>(_Routed()),
      );
      final downstreams = List.generate(
        3,
        (_) => ReadyAndValidInterface<_Routed>(_Routed()),
      );
      final switchModule = ReadyValidSwitch<_Routed>(
        clk: clk,
        reset: reset,
        upstreams: upstreams,
        downstreams: downstreams,
        destinationGenerator: (data) => data.tag,
      );
      await switchModule.build();
      unawaited(Simulator.run());

      reset.inject(1);
      for (final upstream in upstreams) {
        upstream.valid.inject(0);
        upstream.data.data.inject(0);
        upstream.data.tag.inject(0);
      }
      for (final downstream in downstreams) {
        downstream.ready.inject(1);
      }
      await clk.nextPosedge;
      reset.inject(0);

      upstreams[0].valid.inject(1);
      upstreams[0].data.data.inject(0x10);
      upstreams[0].data.tag.inject(0);
      upstreams[1].valid.inject(1);
      upstreams[1].data.data.inject(0x11);
      upstreams[1].data.tag.inject(0);
      upstreams[2].valid.inject(1);
      upstreams[2].data.data.inject(0x22);
      upstreams[2].data.tag.inject(2);
      await clk.nextPosedge;
      expect(downstreams[0].data.data.previousValue, LogicValue.ofInt(0x10, 8));
      expect(downstreams[2].data.data.previousValue, LogicValue.ofInt(0x22, 8));
      expect(upstreams[0].ready.previousValue, LogicValue.one);
      expect(upstreams[1].ready.previousValue, LogicValue.zero);
      expect(upstreams[2].ready.previousValue, LogicValue.one);

      upstreams[2].valid.inject(0);
      await clk.nextPosedge;
      expect(downstreams[0].data.data.previousValue, LogicValue.ofInt(0x11, 8));
      expect(upstreams[0].ready.previousValue, LogicValue.zero);
      expect(upstreams[1].ready.previousValue, LogicValue.one);

      downstreams[0].ready.inject(0);
      upstreams[0].valid.inject(0);
      await clk.nextPosedge;
      expect(upstreams[1].ready.previousValue, LogicValue.zero);
      expect(downstreams[0].valid.previousValue, LogicValue.one);
      downstreams[0].ready.inject(1);
      await clk.nextPosedge;
      expect(upstreams[1].ready.previousValue, LogicValue.one);

      upstreams[1].data.tag.inject(3);
      await clk.nextPosedge;
      expect(switchModule.invalidRoute.previousValue, LogicValue.ofInt(2, 3));
      expect(upstreams[1].ready.previousValue, LogicValue.zero);
      await Simulator.endSimulation();
    },
  );
}
