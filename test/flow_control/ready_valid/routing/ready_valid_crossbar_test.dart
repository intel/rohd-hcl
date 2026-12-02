// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_crossbar_test.dart
// Exhaustively tests legal two-by-two ready/valid crossbar grants.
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

  test('routes every legal two-by-two external grant matrix', () async {
    final clk = SimpleClockGenerator(10).clk;
    final upstreams = List.generate(
        2, (_) => ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'data')));
    final downstreams = List.generate(
        2, (_) => ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'data')));
    final grant = Logic(width: 4);
    final crossbar = ReadyValidCrossbar<Logic>(
        upstreams: upstreams, downstreams: downstreams, grant: grant);
    await crossbar.build();
    unawaited(Simulator.run());

    for (var input = 0; input < upstreams.length; input++) {
      upstreams[input].data.inject(0x10 + input);
    }

    // Bits are input-major: 0->0, 0->1, 1->0, 1->1.
    for (final grantMask in [0x0, 0x1, 0x2, 0x4, 0x8, 0x9, 0x6]) {
      grant.inject(grantMask);
      for (var validMask = 0; validMask < 4; validMask++) {
        for (var input = 0; input < upstreams.length; input++) {
          upstreams[input].valid.inject((validMask >> input) & 1);
        }
        for (var readyMask = 0; readyMask < 4; readyMask++) {
          for (var output = 0; output < downstreams.length; output++) {
            downstreams[output].ready.inject((readyMask >> output) & 1);
          }
          await clk.nextPosedge;

          for (var output = 0; output < downstreams.length; output++) {
            final input = List.generate(upstreams.length, (input) => input)
                .where((input) =>
                    (grantMask >> (input * downstreams.length + output)) & 1 ==
                    1)
                .firstOrNull;
            final expectedValid =
                input != null && ((validMask >> input) & 1) == 1;
            expect(downstreams[output].valid.previousValue,
                expectedValid ? LogicValue.one : LogicValue.zero,
                reason: 'grant=$grantMask valid=$validMask '
                    'ready=$readyMask output=$output');
            if (expectedValid) {
              expect(downstreams[output].data.previousValue,
                  LogicValue.ofInt(0x10 + input, 8));
            }
          }

          for (var input = 0; input < upstreams.length; input++) {
            var expectedReady = 0;
            for (var output = 0; output < downstreams.length; output++) {
              if (((grantMask >> (input * downstreams.length + output)) & 1) ==
                  1) {
                expectedReady |= (readyMask >> output) & 1;
              }
            }
            expect(upstreams[input].ready.previousValue,
                LogicValue.ofInt(expectedReady, 1),
                reason: 'grant=$grantMask valid=$validMask '
                    'ready=$readyMask input=$input');
          }
        }
      }
    }
    await Simulator.endSimulation();
  });
}
