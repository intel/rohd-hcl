// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// noc_corner_cases_test.dart
// Aggressive corner-case and stress tests for NoC routers, topologies,
// route computers, packetizers, and flit width converters.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  group('RingRouter and RingNetwork corner cases', () {
    test(
        'bubble flow control blocks 2nd local inject while admitting ring '
        'transit', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');
      final pos = RingPosition(nodeCount: 4, index: 0);

      RingFlit<Logic> flit(String name) => RingFlit(
            Logic(name: 'data', width: 8),
            destination: RingCoordinate(nodeCount: 4),
            name: name,
          );

      final ingress = {
        for (final p in pos.ports)
          p: (
            admit: Logic(name: 'admit_${p.name}'),
            flit: flit('in_${p.name}')
          ),
      };
      final take = {
        for (final p in pos.ports) p: Logic(name: 'take_${p.name}')
      };

      final dut = RingRouter<Logic>(
        clk: clk,
        reset: reset,
        position: pos,
        ingress: ingress,
        take: take,
      );
      await dut.build();

      for (final p in pos.ports) {
        ingress[p]!.admit.put(0);
        ingress[p]!.flit.destination.index.put(0);
        ingress[p]!.flit.data.put(0);
        take[p]!.put(0); // Stall all egresses!
      }
      reset.put(1);
      unawaited(Simulator.run());
      try {
        await clk.nextNegedge;
        await clk.nextNegedge;
        reset.put(0);

        // 1. Inject local flit 0xA1 destined for node 2 (clockwise).
        // Latency is 1 (ingress) + 2 (egressDepth=2 elastic pipeline) = 3.
        ingress[RingPort.local]!.admit.put(1);
        ingress[RingPort.local]!.flit.destination.index.put(2);
        ingress[RingPort.local]!.flit.data.put(0xA1);
        await clk.nextNegedge;
        ingress[RingPort.local]!.admit.put(0);
        await clk.nextNegedge;
        await clk.nextNegedge;
        expect(dut.offers[RingPort.clockwise]!.valid.value, LogicValue.one);
        expect(dut.offers[RingPort.clockwise]!.flit.data.value.toInt(), 0xA1);

        // 2. Inject a 2nd local flit 0xA2 destined clockwise. It enters local
        // ingress, but bubble FC must keep it out of clockwise egress (1/2 full).
        ingress[RingPort.local]!.admit.put(1);
        ingress[RingPort.local]!.flit.data.put(0xA2);
        await clk.nextNegedge;
        ingress[RingPort.local]!.admit.put(0);
        await clk.nextNegedge;
        // Local ingress is still occupied because bubble FC blocked movement.
        expect(
          dut.ingressStatus[RingPort.local]!.canAdmit.value,
          LogicValue.zero,
        );

        // 3. Meanwhile, a ring transit flit 0xB1 arriving on clockwise input
        // destined for node 3 MUST be allowed to enter the final bubble slot!
        ingress[RingPort.clockwise]!.admit.put(1);
        ingress[RingPort.clockwise]!.flit.destination.index.put(3);
        ingress[RingPort.clockwise]!.flit.data.put(0xB1);
        await clk.nextNegedge;
        ingress[RingPort.clockwise]!.admit.put(0);
        await clk.nextNegedge;
        // Ring transit moved into clockwise egress, freeing clockwise ingress.
        expect(
          dut.ingressStatus[RingPort.clockwise]!.canAdmit.value,
          LogicValue.one,
        );

        // 4. Drain clockwise egress and verify order: 0xA1, 0xB1, then 0xA2.
        final drained = <int>[];
        take[RingPort.clockwise]!.put(1);
        for (var cycle = 0; cycle < 8; cycle++) {
          if (dut.offers[RingPort.clockwise]!.valid.value == LogicValue.one) {
            drained
                .add(dut.offers[RingPort.clockwise]!.flit.data.value.toInt());
          }
          await clk.nextNegedge;
        }
        expect(drained, [0xA1, 0xB1, 0xA2]);
      } finally {
        await Simulator.endSimulation();
      }
    });

    test('rejects spare out-of-range coordinate on 3-node ring', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');
      final pos = RingPosition(nodeCount: 3, index: 0);
      final ingress = {
        for (final p in pos.ports)
          p: (
            admit: Logic(name: 'admit_${p.name}'),
            flit: RingFlit(
              Logic(width: 8),
              destination: RingCoordinate(nodeCount: 3),
            ),
          ),
      };
      final take = {
        for (final p in pos.ports) p: Logic(name: 'take_${p.name}')
      };

      final dut = RingRouter<Logic>(
        clk: clk,
        reset: reset,
        position: pos,
        ingress: ingress,
        take: take,
      );
      await dut.build();

      for (final p in pos.ports) {
        ingress[p]!.admit.put(0);
        ingress[p]!.flit.destination.index.put(0);
        ingress[p]!.flit.data.put(0);
        take[p]!.put(1);
      }
      reset.put(1);
      unawaited(Simulator.run());
      await clk.nextNegedge;
      reset.inject(0);

      // Spare encoding 3 on a 3-node ring must assert invalidDestination.
      ingress[RingPort.local]!.admit.inject(1);
      ingress[RingPort.local]!.flit.destination.index.inject(3);
      ingress[RingPort.local]!.flit.data.inject(0xEE);
      await clk.nextNegedge;
      expect(
        dut.ingressStatus[RingPort.local]!.invalidDestination.value,
        LogicValue.one,
      );
      expect(
          dut.ingressStatus[RingPort.local]!.canAdmit.value, LogicValue.zero);

      // Ensure no phantom flit leaks out.
      ingress[RingPort.local]!.admit.inject(0);
      for (var c = 0; c < 4; c++) {
        for (final p in pos.ports) {
          expect(dut.offers[p]!.valid.value, LogicValue.zero);
        }
        await clk.nextNegedge;
      }
      await Simulator.endSimulation();
    });

    for (final bidirectional in [false, true]) {
      test(
          '4-node ${bidirectional ? 'bi' : 'uni'} ring delivers all-to-all '
          'traffic under intermittent sink stalls without deadlock', () async {
        final clk = SimpleClockGenerator(10).clk;
        final reset = Logic(name: 'reset');
        const n = 4;

        final upstreams = [
          for (var i = 0; i < n; i++)
            ReadyAndValidInterface<RingFlit<Logic>>(
              RingFlit(
                Logic(width: 8),
                destination: RingCoordinate(nodeCount: n),
              ),
            ),
        ];
        final downstreams = [
          for (var i = 0; i < n; i++)
            ReadyAndValidInterface<RingFlit<Logic>>(
              RingFlit(
                Logic(width: 8),
                destination: RingCoordinate(nodeCount: n),
              ),
            ),
        ];

        final dut = ReadyValidRingNetwork<Logic>(
          clk: clk,
          reset: reset,
          nodeCount: n,
          upstreams: upstreams,
          downstreams: downstreams,
          bidirectional: bidirectional,
        );
        await dut.build();

        // Each node sends 1 flit to every node (including self-loopback).
        final queues = List.generate(
          n,
          (src) => [for (var dst = 0; dst < n; dst++) (dst, (src << 4) | dst)],
        );
        final received = List.generate(n, (_) => <int>[]);

        for (var i = 0; i < n; i++) {
          upstreams[i].valid.put(0);
          upstreams[i].data.destination.index.put(0);
          upstreams[i].data.data.put(0);
          downstreams[i].ready.put(0);
        }
        reset.put(1);
        unawaited(Simulator.run());
        await clk.nextNegedge;
        await clk.nextNegedge;
        reset.put(0);

        for (var cycle = 0; cycle < 120; cycle++) {
          // Drive next queued flit per source and staggered sink backpressure.
          for (var i = 0; i < n; i++) {
            if (queues[i].isNotEmpty) {
              final (dst, payload) = queues[i].first;
              upstreams[i].valid.put(1);
              upstreams[i].data.destination.index.put(dst);
              upstreams[i].data.data.put(payload);
            } else {
              upstreams[i].valid.put(0);
            }
            // Stall each sink every 3rd cycle on a different phase.
            downstreams[i].ready.put((cycle + i) % 3 == 0 ? 0 : 1);
          }

          // Sample combinational handshakes before the upcoming posedge.
          for (var i = 0; i < n; i++) {
            if (queues[i].isNotEmpty &&
                upstreams[i].valid.value == LogicValue.one &&
                upstreams[i].ready.value == LogicValue.one) {
              queues[i].removeAt(0);
            }
            if (downstreams[i].valid.value == LogicValue.one &&
                downstreams[i].ready.value == LogicValue.one) {
              received[i].add(downstreams[i].data.data.value.toInt());
            }
          }
          await clk.nextNegedge;

          if (queues.every((q) => q.isEmpty) &&
              received.every((r) => r.length == n)) {
            break;
          }
        }
        await Simulator.endSimulation();

        for (var dst = 0; dst < n; dst++) {
          final expected = {for (var src = 0; src < n; src++) (src << 4) | dst};
          expect(
            received[dst].length,
            n,
            reason: 'node $dst count: ${received[dst]}',
          );
          expect(received[dst].toSet(), expected, reason: 'node $dst payloads');
        }
      });
    }
  });

  group('MeshRouter and MeshNetwork corner cases', () {
    for (final order in DimensionOrder.values) {
      test(
          '3x3 ${order.name} mesh with turn pruning delivers all-to-all '
          'traffic under backpressure and recovers from mid-flight reset',
          () async {
        final clk = SimpleClockGenerator(10).clk;
        final reset = Logic(name: 'reset');
        const cols = 3;
        const rows = 3;

        final upstreams = [
          for (var y = 0; y < rows; y++)
            [
              for (var x = 0; x < cols; x++)
                ReadyAndValidInterface<MeshFlit<Logic>>(
                  MeshFlit(
                    Logic(width: 8),
                    destination: MeshCoordinate(columns: cols, rows: rows),
                  ),
                ),
            ],
        ];
        final downstreams = [
          for (var y = 0; y < rows; y++)
            [
              for (var x = 0; x < cols; x++)
                ReadyAndValidInterface<MeshFlit<Logic>>(
                  MeshFlit(
                    Logic(width: 8),
                    destination: MeshCoordinate(columns: cols, rows: rows),
                  ),
                ),
            ],
        ];

        final dut = ReadyValidMeshNetwork<Logic>(
          clk: clk,
          reset: reset,
          columns: cols,
          rows: rows,
          upstreams: upstreams,
          downstreams: downstreams,
          dimensionOrder: order,
          ingressDepth: 2,
          pruneIllegalTurns: true,
        );
        await dut.build();

        for (var y = 0; y < rows; y++) {
          for (var x = 0; x < cols; x++) {
            upstreams[y][x].valid.put(0);
            upstreams[y][x].data.destination.x.put(0);
            upstreams[y][x].data.destination.y.put(0);
            upstreams[y][x].data.data.put(0);
            downstreams[y][x].ready.put(0);
          }
        }
        reset.put(1);
        unawaited(Simulator.run());
        await clk.nextNegedge;
        reset.inject(0);

        // Phase 1: Inject flits, then assert reset mid-flight to verify
        // zero stale flits survive reset.
        upstreams[0][0].valid.inject(1);
        upstreams[0][0].data.destination.x.inject(2);
        upstreams[0][0].data.destination.y.inject(2);
        upstreams[0][0].data.data.inject(0xFF);
        await clk.nextNegedge;
        upstreams[0][0].valid.inject(0);
        await clk.nextNegedge;
        reset.inject(1);
        await clk.nextNegedge;
        reset.inject(0);
        for (var y = 0; y < rows; y++) {
          for (var x = 0; x < cols; x++) {
            downstreams[y][x].ready.inject(1);
          }
        }
        for (var c = 0; c < 4; c++) {
          for (var y = 0; y < rows; y++) {
            for (var x = 0; x < cols; x++) {
              expect(downstreams[y][x].valid.value, LogicValue.zero);
            }
          }
          await clk.nextNegedge;
        }

        // Phase 2: All-to-all (81 flits total) with staggered backpressure.
        final queues = List.generate(
          rows * cols,
          (src) => [
            for (var dst = 0; dst < rows * cols; dst++)
              (dst % cols, dst ~/ cols, (src << 4) | dst),
          ],
        );
        final received = List.generate(rows * cols, (_) => <int>[]);

        for (var cycle = 0; cycle < 200; cycle++) {
          for (var y = 0; y < rows; y++) {
            for (var x = 0; x < cols; x++) {
              final id = y * cols + x;
              if (queues[id].isNotEmpty) {
                final (dx, dy, payload) = queues[id].first;
                upstreams[y][x].valid.put(1);
                upstreams[y][x].data.destination.x.put(dx);
                upstreams[y][x].data.destination.y.put(dy);
                upstreams[y][x].data.data.put(payload);
              } else {
                upstreams[y][x].valid.put(0);
              }
              downstreams[y][x].ready.put((cycle + id) % 3 == 0 ? 0 : 1);
            }
          }
          for (var y = 0; y < rows; y++) {
            for (var x = 0; x < cols; x++) {
              final id = y * cols + x;
              if (queues[id].isNotEmpty &&
                  upstreams[y][x].valid.value == LogicValue.one &&
                  upstreams[y][x].ready.value == LogicValue.one) {
                queues[id].removeAt(0);
              }
              if (downstreams[y][x].valid.value == LogicValue.one &&
                  downstreams[y][x].ready.value == LogicValue.one) {
                received[id].add(downstreams[y][x].data.data.value.toInt());
              }
            }
          }
          await clk.nextNegedge;
          if (queues.every((q) => q.isEmpty) &&
              received.every((r) => r.length == rows * cols)) {
            break;
          }
        }
        await Simulator.endSimulation();

        for (var dst = 0; dst < rows * cols; dst++) {
          final expected = {
            for (var src = 0; src < rows * cols; src++) (src << 4) | dst,
          };
          expect(received[dst].length, rows * cols, reason: 'dst $dst count');
          expect(received[dst].toSet(), expected, reason: 'dst $dst payloads');
        }
      });
    }
  });

  group('VirtualChannelRouter corner cases', () {
    test(
        'enforces credit exhaustion/return, VC isolation (HOL bypass), and '
        'noRouteCandidate with iSLIP + sharedCachedHeads', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');

      final ingress = [
        for (var i = 0; i < 2; i++)
          (
            admit: Logic(name: 'admit_$i'),
            request: PoolRequest<Logic>(
              Logic(name: 'data_$i', width: 8),
              poolCount: 2,
              name: 'req_$i',
            ),
          ),
      ];
      final take = [Logic(name: 'take_0'), Logic(name: 'take_1')];
      final creditReturns = [
        for (var i = 0; i < 4; i++) Logic(name: 'cr_$i', width: 2),
      ];

      // Output 0 VC 0 starts with 1 credit; Output 0 VC 1 starts with 2.
      // Payload == 0xFF gets zero output VC candidates -> noRouteCandidate.
      final dut = VirtualChannelRouter<Logic>(
        clk: clk,
        reset: reset,
        ingress: ingress,
        take: take,
        creditReturnCounts: creditReturns,
        inputVcCount: 2,
        outputVcCount: 2,
        inputVcDepth: 4,
        maximumOutputVcCredits: [2, 2, 2, 2],
        initialOutputVcCredits: [1, 2, 2, 2],
        routeCandidateGenerator: (data) => Const(1, width: 2), // always out 0
        outputVcCandidateGenerator: (data, inputPort, inputVc) => mux(
          data.eq(0xFF),
          Const(0, width: 2),
          Const(1 << inputVc, width: 2),
        ),
        isFirst: (data) => Const(1),
        isFinal: (data) => Const(1),
        inputBufferOrganization:
            VirtualChannelInputBufferOrganization.sharedCachedHeads,
        switchAllocator: VirtualChannelSwitchAllocator.iterativeISlip,
        pipelineConfig:
            const VirtualChannelRouterPipelineConfig(routeVcAllocation: true),
      );
      await dut.build();

      for (var i = 0; i < 2; i++) {
        ingress[i].admit.put(0);
        ingress[i].request.pool.put(0);
        ingress[i].request.data.put(0);
        take[i].put(1);
      }
      for (final cr in creditReturns) {
        cr.put(0);
      }
      reset.put(1);
      unawaited(Simulator.run());
      await clk.nextNegedge;
      await clk.nextNegedge;
      reset.inject(0);

      // Send two packets on input 0 VC 0 (1 credit for out 0 VC 0),
      // plus one packet on input 0 VC 1 (2 credits for out 0 VC 1).
      final beforeCredit = <(int, int)>[];
      var sawCreditLimited = false;
      void sampleOut0() {
        if (dut.creditLimitedOutputs.value.toInt() & 1 != 0) {
          sawCreditLimited = true;
        }
        if (dut.offers[0].valid.value == LogicValue.one) {
          beforeCredit.add((
            dut.offers[0].request.pool.value.toInt(),
            dut.offers[0].request.data.value.toInt(),
          ));
        }
      }

      ingress[0].admit.put(1);
      ingress[0].request.pool.put(0);
      ingress[0].request.data.put(0x11);
      sampleOut0();
      await clk.nextNegedge;
      ingress[0].request.data.put(0x12);
      sampleOut0();
      await clk.nextNegedge;
      ingress[0].request.pool.put(1);
      ingress[0].request.data.put(0x21);
      sampleOut0();
      await clk.nextNegedge;
      ingress[0].admit.put(0);

      for (var c = 0; c < 10; c++) {
        sampleOut0();
        await clk.nextNegedge;
      }

      // Return 1 credit to output 0 VC 0 -> 0x12 must now exit.
      creditReturns[0].put(1);
      await clk.nextNegedge;
      creditReturns[0].put(0);

      var saw12 = false;
      for (var c = 0; c < 6; c++) {
        if (dut.offers[0].valid.value == LogicValue.one &&
            dut.offers[0].request.data.value.toInt() == 0x12) {
          expect(dut.offers[0].request.pool.value.toInt(), 0);
          saw12 = true;
          break;
        }
        await clk.nextNegedge;
      }

      // Send unroutable payload 0xFF on input 1 VC 0 -> noRouteCandidate[2].
      ingress[1].admit.put(1);
      ingress[1].request.pool.put(0);
      ingress[1].request.data.put(0xFF);
      await clk.nextNegedge;
      ingress[1].admit.put(0);
      await clk.nextNegedge;
      final noRouteBit = (dut.noRouteCandidate.value.toInt() >> 2) & 1;

      await Simulator.endSimulation();

      expect(beforeCredit, contains((0, 0x11)));
      expect(beforeCredit, contains((1, 0x21)));
      expect(beforeCredit, isNot(contains((0, 0x12))));
      expect(sawCreditLimited, isTrue);
      expect(saw12, isTrue);
      expect(noRouteBit, 1);
    });

    test(
        'maintains multi-flit packet atomicity when two inputs contend for '
        'one output VC', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');

      final ingress = [
        for (var i = 0; i < 2; i++)
          (
            admit: Logic(name: 'admit_$i'),
            request: PoolRequest<Frame<Logic>>(
              Frame(Logic(name: 'd', width: 8)),
              poolCount: 1,
              name: 'req_$i',
            ),
          ),
      ];
      final take = [Logic(name: 'take_0')];
      final creditReturns = [Logic(name: 'cr_0', width: 3)];

      // Encode bit 7 of data as `first` for test convenience.
      final dut = VirtualChannelRouter<Frame<Logic>>(
        clk: clk,
        reset: reset,
        ingress: ingress,
        take: take,
        creditReturnCounts: creditReturns,
        inputVcCount: 1,
        outputVcCount: 1,
        inputVcDepth: 4,
        maximumOutputVcCredits: [8],
        initialOutputVcCredits: [8],
        routeCandidateGenerator: (_) => Const(1),
        isFirst: (f) => f.data[7],
        isFinal: (f) => f.last,
      );
      await dut.build();

      for (var i = 0; i < 2; i++) {
        ingress[i].admit.put(0);
        ingress[i].request.pool.put(0);
        ingress[i].request.data.data.put(0);
        ingress[i].request.data.last.put(0);
      }
      take[0].put(1);
      creditReturns[0].put(0);
      reset.put(1);
      unawaited(Simulator.run());
      await clk.nextNegedge;
      reset.inject(0);

      // Simultaneously feed 3-flit packet A (0x81, 0x02, 0x03) on input 0
      // and 3-flit packet B (0x91, 0x12, 0x13) on input 1.
      final pktA = [(0x81, 0), (0x02, 0), (0x03, 1)];
      final pktB = [(0x91, 0), (0x12, 0), (0x13, 1)];
      final outFlits = <int>[];
      for (var beat = 0; beat < 3; beat++) {
        ingress[0].admit.put(1);
        ingress[0].request.data.data.put(pktA[beat].$1);
        ingress[0].request.data.last.put(pktA[beat].$2);
        ingress[1].admit.put(1);
        ingress[1].request.data.data.put(pktB[beat].$1);
        ingress[1].request.data.last.put(pktB[beat].$2);
        if (dut.offers[0].valid.value == LogicValue.one) {
          outFlits.add(dut.offers[0].request.data.data.value.toInt());
        }
        await clk.nextNegedge;
      }
      ingress[0].admit.put(0);
      ingress[1].admit.put(0);

      for (var c = 0; c < 15; c++) {
        if (dut.offers[0].valid.value == LogicValue.one) {
          outFlits.add(dut.offers[0].request.data.data.value.toInt());
        }
        await clk.nextNegedge;
        if (outFlits.length == 6) {
          break;
        }
      }
      await Simulator.endSimulation();

      // Either A completes entirely before B, or B completes entirely before A.
      expect(
        outFlits,
        anyOf([
          equals([0x81, 0x02, 0x03, 0x91, 0x12, 0x13]),
          equals([0x91, 0x12, 0x13, 0x81, 0x02, 0x03]),
        ]),
      );
    });

    test('rejects iterativeISlip when multiple VCs share an unpipelined input',
        () {
      final clk = Logic();
      final reset = Logic();
      expect(
        () => VirtualChannelRouter<Logic>(
          clk: clk,
          reset: reset,
          ingress: [
            (
              admit: Logic(),
              request: PoolRequest<Logic>(Logic(width: 8), poolCount: 2),
            ),
          ],
          take: [Logic()],
          creditReturnCounts: [Logic(width: 2), Logic(width: 2)],
          inputVcCount: 2,
          outputVcCount: 2,
          inputVcDepth: 2,
          maximumOutputVcCredits: [2, 2],
          initialOutputVcCredits: [2, 2],
          routeCandidateGenerator: (_) => Const(1),
          isFirst: (_) => Const(1),
          isFinal: (_) => Const(1),
          switchAllocator: VirtualChannelSwitchAllocator.iterativeISlip,
        ),
        throwsArgumentError,
      );
    });
  });

  group('Packetizer, Depacketizer, and WidthConverter corner cases', () {
    test(
        'handles single-flit packets, backpressure stalls, and back-to-back '
        'zero-bubble streaming', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');

      NocPacket<Logic, Logic> makePkt(String name) => NocPacket(
            header: Logic(name: '${name}_h', width: 4),
            payload: TypedLogicArray<Logic, LogicValue>(
              [1],
              ({name}) => Logic(name: name ?? 'b', width: 8),
              name: '${name}_p',
            ),
            name: name,
          );

      final pktIn = ReadyAndValidInterface(makePkt('in'));
      final flitMid = ReadyAndValidInterface(
        NocFlit(header: Logic(width: 4), data: Logic(width: 8)),
      );
      final pktOut = ReadyAndValidInterface(makePkt('out'));

      final pack = ReadyValidNocPacketizer(
        clk: clk,
        reset: reset,
        upstream: pktIn,
        downstream: flitMid,
      );
      final depack = ReadyValidNocDepacketizer(
        clk: clk,
        reset: reset,
        upstream: flitMid,
        downstream: pktOut,
      );
      await pack.build();
      await depack.build();

      pktIn.valid.put(0);
      pktIn.data.header.put(0);
      pktIn.data.payload.elements[0].put(0);
      pktOut.ready.put(0);
      reset.put(1);
      unawaited(Simulator.run());
      await clk.nextNegedge;
      reset.inject(0);

      final toSend = [(1, 0x10), (2, 0x20), (3, 0x30)];
      final got = <(int, int)>[];
      final seenTypes = <int>[];

      for (var cycle = 0; cycle < 20; cycle++) {
        if (toSend.isNotEmpty) {
          pktIn.valid.put(1);
          pktIn.data.header.put(toSend.first.$1);
          pktIn.data.payload.elements[0].put(toSend.first.$2);
        } else {
          pktIn.valid.put(0);
        }
        // Stall downstream for first 3 cycles to verify irrevocability.
        pktOut.ready.put(cycle < 3 ? 0 : 1);

        if (toSend.isNotEmpty &&
            pktIn.valid.value == LogicValue.one &&
            pktIn.ready.value == LogicValue.one) {
          toSend.removeAt(0);
        }
        if (flitMid.valid.value == LogicValue.one &&
            flitMid.ready.value == LogicValue.one) {
          seenTypes.add(flitMid.data.flitType.value.toInt());
        }
        if (pktOut.valid.value == LogicValue.one &&
            pktOut.ready.value == LogicValue.one) {
          got.add((
            pktOut.data.header.value.toInt(),
            pktOut.data.payload.elements[0].value.toInt(),
          ));
        }
        await clk.nextNegedge;
        if (got.length == 3) {
          break;
        }
      }
      await Simulator.endSimulation();

      expect(seenTypes, List.filled(3, FlitType.single.index));
      expect(got, [(1, 0x10), (2, 0x20), (3, 0x30)]);
    });

    test('NocDepacketizer flags framingError on bad head/body sequence',
        () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');

      final flitIn = NocFlit(header: Logic(width: 4), data: Logic(width: 8));
      final write = Logic(name: 'write');
      final release = Logic(name: 'release');

      final dut = NocDepacketizer(
        clk: clk,
        reset: reset,
        flit: flitIn,
        flitCount: 3,
        write: write,
        release: release,
      );
      await dut.build();

      flitIn.flitType.put(FlitType.body.index);
      flitIn.header.put(1);
      flitIn.data.put(0xAA);
      write.put(0);
      release.put(1);
      reset.put(1);
      unawaited(Simulator.run());
      await clk.nextNegedge;
      reset.inject(0);

      // Sending body at index 0 must assert framingError.
      write.put(1);
      flitIn.flitType.put(FlitType.body.index);
      final err0 = dut.framingError.value;
      await clk.nextNegedge;

      // Sending head at index 1 must also assert framingError.
      flitIn.flitType.put(FlitType.head.index);
      final err1 = dut.framingError.value;
      await clk.nextNegedge;
      await Simulator.endSimulation();
      expect(err0, LogicValue.one);
      expect(err1, LogicValue.one);
    });

    test('FlitWidthUpsizer completes short packet early on asserted last',
        () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');

      final narrowIn = ReadyAndValidInterface(Frame(Logic(width: 8)));
      final wideOut = ReadyAndValidInterface(
        Frame(
          TypedLogicArray<Logic, LogicValue>(
            [4],
            ({name}) => Logic(name: name ?? 'l', width: 8),
          ),
        ),
      );
      final dut = ReadyValidFlitWidthUpsizer(
        clk: clk,
        reset: reset,
        upstream: narrowIn,
        downstream: wideOut,
      );
      await dut.build();

      narrowIn.valid.put(0);
      narrowIn.data.data.put(0);
      narrowIn.data.last.put(0);
      wideOut.ready.put(1);
      reset.put(1);
      unawaited(Simulator.run());
      await clk.nextNegedge;
      reset.inject(0);

      // Send only 2 beats of a ratio-4 upsizer, with last=1 on beat 1.
      narrowIn.valid.inject(1);
      narrowIn.data.data.inject(0x41);
      narrowIn.data.last.inject(0);
      await clk.nextNegedge;
      narrowIn.data.data.inject(0x42);
      narrowIn.data.last.inject(1);
      await clk.nextNegedge;
      narrowIn.valid.inject(0);

      var sawShort = false;
      for (var c = 0; c < 4; c++) {
        if (wideOut.valid.value == LogicValue.one) {
          expect(wideOut.data.data.elements[0].value.toInt(), 0x41);
          expect(wideOut.data.data.elements[1].value.toInt(), 0x42);
          expect(wideOut.data.last.value.toInt(), 1);
          sawShort = true;
          break;
        }
        await clk.nextNegedge;
      }
      await Simulator.endSimulation();
      expect(sawShort, isTrue);
    });
  });

  group('Exhaustive route-computer invariants', () {
    test('Odd-Even never returns empty mask or illegal turn across 4x4 mesh',
        () async {
      final cur = MeshCoordinate(columns: 4, rows: 4);
      final dst = MeshCoordinate(columns: 4, rows: 4);
      final oe = MeshRouteCandidateComputer(
        current: cur,
        destination: dst,
        algorithm: MeshRoutingAlgorithm.oddEven,
      );
      await oe.build();

      for (var fx = 0; fx < 4; fx++) {
        for (var fy = 0; fy < 4; fy++) {
          for (var tx = 0; tx < 4; tx++) {
            for (var ty = 0; ty < 4; ty++) {
              cur.x.put(fx);
              cur.y.put(fy);
              dst.x.put(tx);
              dst.y.put(ty);
              final mask = oe.candidateMask.value.toInt();
              expect(oe.invalidCoordinate.value, LogicValue.zero);
              expect(mask, isNonZero, reason: '($fx,$fy)->($tx,$ty)');
              if (fx == 0) {
                expect(mask & (1 << MeshPort.west.index), 0);
              }
              if (fx == 3) {
                expect(mask & (1 << MeshPort.east.index), 0);
              }
              if (fy == 0) {
                expect(mask & (1 << MeshPort.north.index), 0);
              }
              if (fy == 3) {
                expect(mask & (1 << MeshPort.south.index), 0);
              }
              // Even column with dx > 0 must not offer N/S (E->N/S forbidden).
              if (fx.isEven && tx > fx) {
                expect(mask & (1 << MeshPort.north.index), 0);
                expect(mask & (1 << MeshPort.south.index), 0);
              }
              // Odd column with dx < 0 and dy != 0 must not offer W.
              if (fx.isOdd && tx < fx && ty != fy) {
                expect(mask & (1 << MeshPort.west.index), 0);
              }
            }
          }
        }
      }
    });

    test('LookaheadRouteComputer matches next-hop DOR exhaustively on 3x3',
        () async {
      for (final order in DimensionOrder.values) {
        final cur = MeshCoordinate(columns: 3, rows: 3);
        final dst = MeshCoordinate(columns: 3, rows: 3);
        final la = LookaheadRouteComputer(
          current: cur,
          destination: dst,
          order: order,
        );
        final stepCur = MeshCoordinate(columns: 3, rows: 3);
        final stepDst = MeshCoordinate(columns: 3, rows: 3);
        final ref = DimensionOrderedRouteComputer(
          current: stepCur,
          destination: stepDst,
          order: order,
        );
        await la.build();
        await ref.build();

        for (var fx = 0; fx < 3; fx++) {
          for (var fy = 0; fy < 3; fy++) {
            for (var tx = 0; tx < 3; tx++) {
              for (var ty = 0; ty < 3; ty++) {
                cur.x.put(fx);
                cur.y.put(fy);
                dst.x.put(tx);
                dst.y.put(ty);
                final first = MeshPort.values[la.port.value.toInt()];
                var nx = fx;
                var ny = fy;
                switch (first) {
                  case MeshPort.east:
                    nx++;
                  case MeshPort.west:
                    nx--;
                  case MeshPort.south:
                    ny++;
                  case MeshPort.north:
                    ny--;
                  case MeshPort.local:
                    break;
                }
                stepCur.x.put(nx);
                stepCur.y.put(ny);
                stepDst.x.put(tx);
                stepDst.y.put(ty);
                expect(
                  la.nextPort.value.toInt(),
                  ref.port.value.toInt(),
                  reason: '${order.name} ($fx,$fy)->($tx,$ty)',
                );
              }
            }
          }
        }
      }
    });
  });
}
