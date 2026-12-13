// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_routing_test.dart
// Exhaustively tests ready/valid demux and broadcast-fork routing behavior.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('demux exhaustively routes valid and ready through its selection',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final upstream =
        ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final downstreams = List.generate(
        3, (_) => ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'data')));
    final select = Logic(width: 2);
    final demux = ReadyValidDemux<Logic>(
        upstream: upstream, downstreams: downstreams, select: select);
    await demux.build();
    unawaited(Simulator.run());

    upstream.data.inject(0x5a);
    for (var valid = 0; valid <= 1; valid++) {
      upstream.valid.inject(valid);
      for (var selected = 0; selected < 4; selected++) {
        select.inject(selected);
        for (var readyMask = 0; readyMask < 8; readyMask++) {
          for (var index = 0; index < downstreams.length; index++) {
            downstreams[index].ready.inject((readyMask >> index) & 1);
          }
          await clk.nextPosedge;

          final selectionInRange = selected < downstreams.length;
          final expectedReady = selectionInRange && valid == 1
              ? (readyMask >> selected) & 1
              : selectionInRange
                  ? (readyMask >> selected) & 1
                  : 0;
          expect(
              upstream.ready.previousValue, LogicValue.ofInt(expectedReady, 1),
              reason: 'valid=$valid selected=$selected readyMask=$readyMask');
          for (var index = 0; index < downstreams.length; index++) {
            final expectedValid = valid == 1 && index == selected;
            expect(downstreams[index].valid.previousValue,
                expectedValid ? LogicValue.one : LogicValue.zero);
            if (expectedValid) {
              expect(downstreams[index].data.previousValue,
                  LogicValue.ofInt(0x5a, 8));
            }
          }
        }
      }
    }
    await Simulator.endSimulation();
  });

  test('broadcast fork transfers only when every consumer is ready', () async {
    final clk = SimpleClockGenerator(10).clk;
    final upstream =
        ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'data'));
    final downstreams = List.generate(
        3, (_) => ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'data')));
    final fork = ReadyValidBroadcastFork<Logic>(
        upstream: upstream, downstreams: downstreams);
    await fork.build();
    unawaited(Simulator.run());

    upstream.valid.inject(1);
    upstream.data.inject(0xa5);
    for (var readyMask = 0; readyMask < 8; readyMask++) {
      for (var index = 0; index < downstreams.length; index++) {
        downstreams[index].ready.inject((readyMask >> index) & 1);
      }
      await clk.nextPosedge;

      final allReady = readyMask == 7;
      expect(upstream.ready.previousValue,
          allReady ? LogicValue.one : LogicValue.zero);
      for (final downstream in downstreams) {
        expect(downstream.valid.previousValue,
            allReady ? LogicValue.one : LogicValue.zero);
        if (allReady) {
          expect(downstream.data.previousValue, LogicValue.ofInt(0xa5, 8));
        }
      }
    }
    await Simulator.endSimulation();
  });
}
