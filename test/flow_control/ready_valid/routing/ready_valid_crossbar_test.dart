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

  test(
    'scheduled crossbar preserves typed payloads and reports transfers',
    () async {
      final framed = Frame(Logic(name: 'word', width: 7));
      final packed = Logic(width: 8);
      final services = Logic(width: 3);
      final offers = Logic(width: 2);
      final dut = Crossbar<Logic>(
        inputData: [packed, framed],
        inputOffers: offers,
        outputServices: services,
        grant: Const(0x0c, width: 6),
        outputSchemas: [framed.clone(), framed.clone(), framed.clone()],
      );
      await dut.build();

      packed.put(0x35);
      framed.data.put(0x2a);
      framed.last.put(1);
      offers.put(3);
      services.put(4);
      expect(dut.outputOffered.value.toInt(), 5);
      expect(dut.inputAccepted.value.toInt(), 1);
      expect(dut.outputAccepted.value.toInt(), 4);
      final first = dut.outputData[0];
      expect(first, isA<Frame<Logic>>());
      expect(first.value, framed.value);
      expect(dut.outputData[2].value, packed.value);

      offers.put(2);
      services.put(5);
      expect(dut.inputCanAccept.value.toInt(), 3);
      expect(dut.outputOffered.value.toInt(), 1);
      expect(dut.inputAccepted.value.toInt(), 2);
      expect(dut.outputAccepted.value.toInt(), 1);
    },
  );

  test('a packed input cannot hide competing declared schemas', () {
    final framed = Frame(Logic(name: 'word', width: 7));
    final tagged = Tagged(Logic(name: 'word', width: 7), tagWidth: 1);
    expect(
      () => Crossbar<Logic>(
        inputData: [Logic(width: 8), framed, tagged],
        inputOffers: Logic(width: 3),
        outputServices: Logic(),
        grant: Logic(width: 3),
      ),
      throwsArgumentError,
    );
  });

  test('routes every legal two-by-two external grant matrix', () async {
    final clk = SimpleClockGenerator(10).clk;
    final upstreams = List.generate(
      2,
      (_) => ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'data')),
    );
    final downstreams = List.generate(
      2,
      (_) => ReadyAndValidInterface<Logic>(Logic(width: 8, name: 'data')),
    );
    final grant = Logic(width: 4);
    final crossbar = ReadyValidCrossbar<Logic>(
      upstreams: upstreams,
      downstreams: downstreams,
      grant: grant,
    );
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
                .where(
                  (input) =>
                      (grantMask >> (input * downstreams.length + output)) &
                          1 ==
                      1,
                )
                .firstOrNull;
            final expectedValid =
                input != null && ((validMask >> input) & 1) == 1;
            expect(
              downstreams[output].valid.previousValue,
              expectedValid ? LogicValue.one : LogicValue.zero,
              reason: 'grant=$grantMask valid=$validMask '
                  'ready=$readyMask output=$output',
            );
            if (expectedValid) {
              expect(
                downstreams[output].data.previousValue,
                LogicValue.ofInt(0x10 + input, 8),
              );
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
            expect(
              upstreams[input].ready.previousValue,
              LogicValue.ofInt(expectedReady, 1),
              reason: 'grant=$grantMask valid=$validMask '
                  'ready=$readyMask input=$input',
            );
          }
        }
      }
    }
    await Simulator.endSimulation();
  });
}
