// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_selective_fork_replacement_test.dart
// Tests bubble-free final-completion replacement.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Payload extends LogicStructure {
  Logic get data => elements[0];
  Logic get tag => elements[1];

  _Payload()
      : super(
          [
            Logic(name: 'data', width: 8),
            Logic(name: 'tag', width: 2),
          ],
          name: 'payload',
        );

  _Payload._clone(LogicStructure original, {String? name})
      : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name ?? original.name,
        );

  @override
  _Payload clone({String? name}) => _Payload._clone(this, name: name);
}

void main() {
  tearDown(Simulator.reset);

  for (final outputCount in [1, 2, 4]) {
    test(
      'replaces final transfer without a bubble for $outputCount outputs',
      () async {
        final clk = SimpleClockGenerator(10).clk;
        final reset = Logic();
        final upstream = ReadyAndValidInterface<_Payload>(_Payload());
        final downstreams = List.generate(
          outputCount,
          (_) => ValidThenReadyInterface<_Payload>(_Payload()),
        );
        final selection = Logic(width: outputCount);
        final fork = ReadyValidSelectiveFork<_Payload>(
          clk: clk,
          reset: reset,
          upstream: upstream,
          downstreams: downstreams,
          selection: selection,
        );
        await fork.build();
        unawaited(Simulator.run());

        reset.inject(1);
        upstream.valid.inject(0);
        selection.inject(0);
        for (final downstream in downstreams) {
          downstream.ready.inject(0);
        }
        await clk.nextPosedge;
        reset.inject(0);

        final allSelected = (1 << outputCount) - 1;
        final finalIndex = outputCount - 1;
        final finalBit = 1 << finalIndex;
        upstream.valid.inject(1);
        upstream.data.data.inject(0xc1);
        upstream.data.tag.inject(1);
        selection.inject(allSelected);
        await clk.nextPosedge;
        upstream.valid.inject(0);

        final skewAdvance = allSelected & ~finalBit;
        if (skewAdvance != 0) {
          for (var index = 0; index < outputCount; index++) {
            downstreams[index].ready.inject((skewAdvance >> index) & 1);
          }
          await clk.nextPosedge;
          for (var index = 0; index < outputCount; index++) {
            downstreams[index].ready.inject(0);
            expect(
              downstreams[index].valid.value,
              index == finalIndex ? LogicValue.one : LogicValue.zero,
            );
          }
        }

        downstreams[finalIndex].ready.inject(1);
        upstream.valid.inject(1);
        upstream.data.data.inject(0xc2);
        upstream.data.tag.inject(2);
        selection.inject(1);
        await Simulator.tick();
        expect(upstream.ready.value, LogicValue.one);
        expect(
          downstreams[finalIndex].data.data.value,
          LogicValue.ofInt(0xc1, 8),
        );
        await clk.nextPosedge;

        upstream.valid.inject(0);
        downstreams[finalIndex].ready.inject(0);
        await Simulator.tick();
        expect(fork.occupied.value, LogicValue.one);
        expect(downstreams[0].valid.value, LogicValue.one);
        expect(
          downstreams[0].data.data.value,
          LogicValue.ofInt(0xc2, 8),
        );
        for (var index = 1; index < outputCount; index++) {
          expect(downstreams[index].valid.value, LogicValue.zero);
        }

        downstreams[0].ready.inject(1);
        upstream.valid.inject(1);
        upstream.data.data.inject(0xc3);
        upstream.data.tag.inject(3);
        selection.inject(0);
        await Simulator.tick();
        expect(upstream.ready.value, LogicValue.one);
        expect(
          downstreams[0].data.data.value,
          LogicValue.ofInt(0xc2, 8),
        );
        await clk.nextPosedge;

        upstream.valid.inject(0);
        downstreams[0].ready.inject(0);
        await Simulator.tick();
        expect(fork.occupied.value, LogicValue.zero);
        expect(upstream.ready.value, LogicValue.one);
        for (final downstream in downstreams) {
          expect(downstream.valid.value, LogicValue.zero);
        }

        await Simulator.endSimulation();
      },
    );
  }
}
