// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi_stream_compliance_test.dart
// Tests AXI-Stream framing, byte qualifiers, and backpressure.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:logging/logging.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';
import 'package:test/test.dart';

class _StreamTest extends Test {
  final Logic clk;
  final Logic resetN;
  late final Future<void> Function() scenario;

  _StreamTest(this.clk, this.resetN)
      : super('stream', randomSeed: 123, printLevel: Level.SEVERE) {
    clk <= SimpleClockGenerator(10).clk;
    resetN.put(0);
  }

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));
    final objection = phase.raiseObjection('stream trace');
    try {
      await clk.waitCycles(2);
      await clk.nextNegedge;
      await scenario();
    } finally {
      objection.drop();
    }
  }

  Future<void> edge() async {
    await clk.nextPosedge;
    await clk.nextNegedge;
  }

  Future<void> deassertReset() async {
    await clk.nextPosedge;
    resetN.inject(1);
    await clk.nextNegedge;
  }

  Future<void> releaseReset() async {
    await deassertReset();
    await edge();
    await edge();
  }
}

void main() {
  setUp(() => Simulator.setMaxSimTime(4000));
  tearDown(Test.reset);

  for (final useWakeup in [false, true]) {
    test(
      'MSI preserves the fixed 64-bit stream profile (wake-up $useWakeup)',
      () async {
        final sys = Axi5SystemInterface();
        final stream = Axi5MsiInterface(useWakeup: useWakeup);
        final bench = _StreamTest(sys.clk, sys.resetN);
        final sender = Axi5StreamMainAgent(
          sys: sys,
          stream: stream,
          parent: bench,
        );
        final checker = AxiStreamChannelChecker.axi5(
          sys: sys,
          stream: stream,
          parent: bench,
        );
        final received = <Axi5StreamPacket>[];
        Axi5StreamMonitor(
          sys: sys,
          strm: stream,
          parent: bench,
        ).stream.listen(received.add);
        final pinNames = [
          'TVALID',
          'TREADY',
          'TDATA',
          if (useWakeup) 'TWAKEUP',
        ];
        for (final profile in [stream, stream.clone()]) {
          expect(profile.ports.keys, unorderedEquals(pinNames));
          expect(profile.data!.width, 64);
        }
        stream.ready!.put(0);
        final message = BigInt.parse('fedcba9876543210', radix: 16);
        bench.scenario = () async {
          final item = Axi5StreamPacket(
            data: message,
            wakeup: useWakeup ? true : null,
          );
          sender.sequencer.add(item);
          await bench.releaseReset();
          await bench.edge();
          expect(stream.valid.value, LogicValue.one);
          expect(received, isEmpty);
          stream.ready!.put(1);
          await bench.edge();
          await item.completed;
        };
        await bench.start();
        expect(received.single.data, message);
        expect(received.single.last, isNull);
        expect(received.single.wakeup, useWakeup ? true : null);
        expect(checker.violations, isEmpty);
      },
    );
  }

  test(
    'AXI4-Stream drives packed beats and completes only on final handshake',
    () async {
      final sys = Axi4SystemInterface();
      final stream = Axi4StreamInterface(dataWidth: 16, userWidth: 4);
      final bench = _StreamTest(sys.clk, sys.resetN);
      final agent = Axi4StreamMainAgent(
        sIntf: sys,
        rIntf: stream,
        parent: bench,
        timeoutCycles: 3,
      );
      final checker = AxiStreamChannelChecker.axi4(
        sys: sys,
        stream: stream,
        parent: bench,
      );
      final frames = <Axi4StreamPacket>[];
      Axi4StreamMonitor(
        sIntf: sys,
        rIntf: stream,
        parent: bench,
      ).stream.listen(frames.add);
      stream.ready.put(0);
      final acceptedTimes = <int>[];
      sys.clk.posedge.listen((_) {
        if (stream.valid.previousValue == LogicValue.one &&
            stream.ready.previousValue == LogicValue.one) {
          acceptedTimes.add(Simulator.time);
        }
      });

      bench.scenario = () async {
        final packet = Axi4StreamPacket(
          data: LogicValue.ofInt(0x5544332211, 40),
          strb: LogicValue.ofInt(0x15, 5),
          userByBeat: [
            for (final value in [1, 2, 3]) LogicValue.ofInt(value, 4),
          ],
        );
        int? completedAt;
        unawaited(packet.completed.then((_) => completedAt = Simulator.time));
        agent.sequencer.add(packet);

        await bench.deassertReset();
        await bench.edge();
        expect(stream.valid.value, LogicValue.zero);
        await bench.edge();
        expect(stream.valid.value, LogicValue.one);
        await bench.edge();
        expect(acceptedTimes, isEmpty);

        stream.ready.put(1);
        await bench.edge();
        await bench.edge();
        stream.ready.put(0);
        await bench.edge();
        expect(completedAt, isNull);
        expect(stream.last.value, LogicValue.one);
        expect(stream.data.value.toInt(), 0x55);
        expect(stream.keep.value.toInt(), 1);
        expect(stream.strb.value.toInt(), 1);
        stream.ready.put(1);
        await bench.edge();
        expect(acceptedTimes, hasLength(3));
        expect(completedAt, acceptedTimes.last);

        final observed = frames.single;
        expect(observed.data, LogicValue.ofInt(0x5544332211, 48));
        expect(observed.keep!.toInt(), 0x1f);
        expect(observed.strb!.toInt(), 0x15);
        expect(observed.userByBeat!.map((user) => user.toInt()), [1, 2, 3]);
        expect(observed.user!.toInt(), 3);
      };
      await bench.start();
      expect(checker.violations, isEmpty);
    },
  );

  test('AXI4 monitor frames interleaved streams using pre-edge data', () async {
    final sys = Axi4SystemInterface();
    final stream = Axi4StreamInterface(dataWidth: 8, destWidth: 3);
    final bench = _StreamTest(sys.clk, sys.resetN);
    final checker = AxiStreamChannelChecker.axi4(
      sys: sys,
      stream: stream,
      parent: bench,
    );
    final frames = <Axi4StreamPacket>[];
    Axi4StreamMonitor(
      sIntf: sys,
      rIntf: stream,
      parent: bench,
    ).stream.listen(frames.add);
    stream.valid.put(0);
    stream.ready.put(1);
    stream.keep.put(1);
    stream.strb.put(1);
    Sequential(sys.clk, [
      If(
        ~sys.resetN,
        then: [stream.data < 0x10],
        orElse: [
          If(
            stream.valid & stream.ready,
            then: [stream.data < stream.data + 1],
          ),
        ],
      ),
    ]);

    bench.scenario = () async {
      await bench.releaseReset();
      stream.valid.put(1);
      for (final (id, dest, last) in [
        (1, 1, 0),
        (1, 2, 0),
        (2, 1, 0),
        (1, 2, 1),
        (2, 1, 1),
        (1, 1, 1),
      ]) {
        stream.id!.put(id);
        stream.dest!.put(dest);
        stream.last.put(last);
        await bench.edge();
      }
      stream.valid.put(0);
    };
    await bench.start();
    expect(
      frames.map(
        (frame) => (frame.id!.toInt(), frame.dest!.toInt(), frame.data.toInt()),
      ),
      [(1, 2, 0x1311), (2, 1, 0x1412), (1, 1, 0x1510)],
    );
    expect(checker.violations, isEmpty);
  });

  test(
    'reset fails a partial AXI4 packet and clears its monitor frame',
    () async {
      final sys = Axi4SystemInterface();
      final stream = Axi4StreamInterface(dataWidth: 8, idWidth: 0);
      final bench = _StreamTest(sys.clk, sys.resetN);
      final sender = Axi4StreamMainAgent(
        sIntf: sys,
        rIntf: stream,
        parent: bench,
      );
      final checker = AxiStreamChannelChecker.axi4(
        sys: sys,
        stream: stream,
        parent: bench,
      );
      final frames = <Axi4StreamPacket>[];
      Axi4StreamMonitor(
        sIntf: sys,
        rIntf: stream,
        parent: bench,
      ).stream.listen(frames.add);
      stream.ready.put(1);
      bench.scenario = () async {
        final partial = Axi4StreamPacket(data: LogicValue.ofInt(0x2211, 16));
        final next = Axi4StreamPacket(data: LogicValue.ofInt(0x33, 8));
        final failed = expectLater(partial.completed, throwsStateError);
        sender.sequencer
          ..add(partial)
          ..add(next);
        await bench.releaseReset();
        expect(stream.data.value.toInt(), 0x11);
        await bench.edge();
        expect(stream.data.value.toInt(), 0x22);
        stream.ready.put(0);
        await bench.edge();
        sys.resetN.put(0);
        await bench.edge();
        await failed;
        expect(frames, isEmpty);
        stream.ready.put(1);
        await bench.releaseReset();
        await bench.edge();
        await next.completed;
      };
      await bench.start();
      expect(frames.single.data.toInt(), 0x33);
      expect(checker.violations, isEmpty);
    },
  );

  test(
    'AXI5-Stream defaults strobe to keep and preserves wide TUSER',
    () async {
      final sys = Axi5SystemInterface();
      final stream = Axi5StreamInterface(
        dataWidth: 16,
        userWidth: 4,
        useKeep: true,
        useStrb: true,
        useLast: true,
        useWakeup: true,
      );
      final bench = _StreamTest(sys.clk, sys.resetN);
      final sender = Axi5StreamMainAgent(
        sys: sys,
        stream: stream,
        parent: bench,
      );
      final checker = AxiStreamChannelChecker.axi5(
        sys: sys,
        stream: stream,
        parent: bench,
      );
      final beats = <Axi5StreamPacket>[];
      Axi5StreamMonitor(
        sys: sys,
        strm: stream,
        parent: bench,
      ).stream.listen(beats.add);
      stream.ready!.put(0);

      bench.scenario = () async {
        final data = Axi5StreamPacket(
          data: BigInt.from(0x3311),
          keep: 1,
          user: 0xb,
          last: false,
          wakeup: true,
        );
        final end = Axi5StreamPacket(data: BigInt.zero, keep: 0, wakeup: true);
        sender.sequencer
          ..add(data)
          ..add(end);
        await bench.releaseReset();
        await bench.edge();
        expect(beats, isEmpty);
        expect(stream.wakeup!.value, LogicValue.one);
        stream.ready!.put(1);
        await bench.edge();
        await bench.edge();
        await end.completed;

        final bad = Axi5StreamPacket(data: BigInt.zero, keep: 0, strb: 1);
        final rejected = expectLater(
          bad.completed,
          throwsA(isA<RohdHclException>()),
        );
        sender.sequencer.add(bad);
        await bench.edge();
        await rejected;
      };
      await bench.start();
      expect(stream.clone().user!.width, 4);
      expect(
        beats.map((beat) => (beat.keep, beat.strb, beat.user, beat.last)),
        [(1, 1, 0xb, false), (0, 0, 0, true)],
      );
      expect(sender.driver.linkUtilization, closeTo(2 / 3, 0.00001));
      expect(checker.violations, isEmpty);
    },
  );

  test(
    'checks valid lanes and wake-up across a stall, not inactive bytes',
    () async {
      final sys = Axi5SystemInterface();
      final stream = Axi5StreamInterface(
        dataWidth: 16,
        userWidth: 4,
        useKeep: true,
        useStrb: true,
        useLast: true,
        useWakeup: true,
        idWidth: 0,
      );
      final bench = _StreamTest(sys.clk, sys.resetN);
      final checker = AxiStreamChannelChecker.axi5(
        sys: sys,
        stream: stream,
        parent: bench,
        userBitsPerByte: 2,
        reportViolations: false,
      );
      stream.valid.put(0);
      stream.ready!.put(1);
      bench.scenario = () async {
        await bench.deassertReset();
        await bench.edge();
        stream.valid.put(1);
        await bench.edge();
        expect(checker.violations, [startsWith('axis.valid_in_reset')]);

        stream.ready!.put(0);
        stream.keep!.put(1);
        stream.strb!.put(1);
        stream.last!.put(1);
        stream.data!.put(0x2211);
        stream.user!.put(0x5);
        stream.wakeup!.put(0);
        await bench.edge();
        stream.wakeup!.put(1);
        stream.data!.put(0x9911);
        stream.user!.put(0xd);
        await bench.edge();
        expect(checker.violations, [startsWith('axis.valid_in_reset')]);

        stream.ready!.put(1);
        stream.wakeup!.put(0);
        stream.data!.put(0x9922);
        await bench.edge();
        stream.strb!.put(2);
        await bench.edge();

        stream.ready!.put(0);
        stream.strb!.put(1);
        await bench.edge();
        stream.valid.put(0);
        await bench.edge();
      };
      await bench.start();
      final rules = [
        startsWith('axis.valid_in_reset'),
        startsWith('rv.payload_stable_while_stalled'),
        startsWith('axis.wakeup_held'),
        startsWith('axis.strb_outside_keep'),
        startsWith('rv.valid_held_while_stalled'),
      ];
      expect(checker.violations, unorderedEquals(rules));
    },
  );

  test(
    'AXI5-Stream observes data-less transfers without inventing TLAST',
    () async {
      final sys = Axi5SystemInterface();
      final stream = Axi5StreamInterface(dataWidth: 0, idWidth: 0);
      final bench = _StreamTest(sys.clk, sys.resetN);
      final sender = Axi5StreamMainAgent(
        sys: sys,
        stream: stream,
        parent: bench,
      );
      final checker = AxiStreamChannelChecker.axi5(
        sys: sys,
        stream: stream,
        parent: bench,
      );
      final beats = <Axi5StreamPacket>[];
      Axi5StreamMonitor(
        sys: sys,
        strm: stream,
        parent: bench,
      ).stream.listen(beats.add);
      stream.ready!.put(1);
      bench.scenario = () async {
        final event = Axi5StreamPacket(data: BigInt.zero);
        sender.sequencer.add(event);
        await bench.releaseReset();
        await bench.edge();
        await event.completed;
      };
      await bench.start();
      expect(beats.single.last, isNull);
      expect(beats.single.data, BigInt.zero);
      expect(checker.violations, isEmpty);
    },
  );

  test(
    'continuous profile rejects interleaving and illegal null lanes',
    () async {
      final sys = Axi5SystemInterface();
      final stream = Axi5StreamInterface(
        dataWidth: 16,
        useKeep: true,
        useLast: true,
      );
      final bench = _StreamTest(sys.clk, sys.resetN);
      final checker = AxiStreamChannelChecker.axi5(
        sys: sys,
        stream: stream,
        parent: bench,
        continuousPackets: true,
        reportViolations: false,
      );
      stream.valid.put(0);
      stream.ready!.put(1);
      stream.data!.put(0x1234);
      bench.scenario = () async {
        await bench.releaseReset();
        stream.valid.put(1);
        for (final (id, last, keep) in [(1, 0, 3), (1, 1, 1), (2, 1, 0)]) {
          stream.id!.put(id);
          stream.last!.put(last);
          stream.keep!.put(keep);
          await bench.edge();
        }
        expect(checker.violations, isEmpty);
        stream.last!.put(0);
        stream.keep!.put(1);
        await bench.edge();
        stream.id!.put(3);
        stream.last!.put(1);
        stream.keep!.put(2);
        await bench.edge();
        stream.valid.put(0);
      };
      await bench.start();
      expect(checker.violations, [
        startsWith('axis.continuous_keep'),
        startsWith('axis.continuous_identity'),
        startsWith('axis.continuous_keep'),
      ]);
    },
  );
}
