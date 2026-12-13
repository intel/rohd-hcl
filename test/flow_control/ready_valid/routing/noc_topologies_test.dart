// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// noc_topologies_test.dart
// End-to-end tests for ReadyValidMeshNetwork and ReadyValidRingNetwork
// (unidirectional and bidirectional with bubble flow control).
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  group('ReadyValidMeshNetwork', () {
    test('routes diagonal traffic across a 2x2 mesh with turn pruning',
        () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');
      const cols = 2;
      const rows = 2;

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
        pruneIllegalTurns: true,
      );
      await dut.build();

      for (var y = 0; y < rows; y++) {
        for (var x = 0; x < cols; x++) {
          upstreams[y][x].valid.put(0);
          upstreams[y][x].data.destination.x.put(x);
          upstreams[y][x].data.destination.y.put(y);
          upstreams[y][x].data.data.put(0);
          downstreams[y][x].ready.put(1);
        }
      }
      reset.put(1);
      unawaited(Simulator.run());
      await clk.nextNegedge;
      await clk.nextNegedge;
      reset.inject(0);

      // Inject simultaneously: (0,0)->(1,1) with 0x5A, (1,1)->(0,0) with 0xA5.
      upstreams[0][0].valid.inject(1);
      upstreams[0][0].data.destination.x.inject(1);
      upstreams[0][0].data.destination.y.inject(1);
      upstreams[0][0].data.data.inject(0x5A);

      upstreams[1][1].valid.inject(1);
      upstreams[1][1].data.destination.x.inject(0);
      upstreams[1][1].data.destination.y.inject(0);
      upstreams[1][1].data.data.inject(0xA5);

      await clk.nextNegedge;
      upstreams[0][0].valid.inject(0);
      upstreams[1][1].valid.inject(0);

      var got00 = false;
      var got11 = false;
      for (var cycle = 0; cycle < 12; cycle++) {
        if (downstreams[1][1].valid.value == LogicValue.one) {
          expect(downstreams[1][1].data.data.value.toInt(), 0x5A);
          got11 = true;
        }
        if (downstreams[0][0].valid.value == LogicValue.one) {
          expect(downstreams[0][0].data.data.value.toInt(), 0xA5);
          got00 = true;
        }
        if (got00 && got11) {
          break;
        }
        await clk.nextNegedge;
      }
      await Simulator.endSimulation();
      expect(got00, isTrue);
      expect(got11, isTrue);
    });
  });

  group('ReadyValidRingNetwork', () {
    test('routes shortest path on a 4-node bidirectional ring with bubble FC',
        () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');
      const n = 4;

      final upstreams = [
        for (var i = 0; i < n; i++)
          ReadyAndValidInterface<RingFlit<Logic>>(
            RingFlit(Logic(width: 8),
                destination: RingCoordinate(nodeCount: n)),
          ),
      ];
      final downstreams = [
        for (var i = 0; i < n; i++)
          ReadyAndValidInterface<RingFlit<Logic>>(
            RingFlit(Logic(width: 8),
                destination: RingCoordinate(nodeCount: n)),
          ),
      ];

      final dut = ReadyValidRingNetwork<Logic>(
        clk: clk,
        reset: reset,
        nodeCount: n,
        upstreams: upstreams,
        downstreams: downstreams,
        bidirectional: true,
      );
      await dut.build();

      for (var i = 0; i < n; i++) {
        upstreams[i].valid.put(0);
        upstreams[i].data.destination.index.put(i);
        upstreams[i].data.data.put(0);
        downstreams[i].ready.put(1);
      }
      reset.put(1);
      unawaited(Simulator.run());
      await clk.nextNegedge;
      await clk.nextNegedge;
      reset.inject(0);

      // Node 0 -> Node 3 (ccw 1 hop) and Node 3 -> Node 1 (2 hops).
      upstreams[0].valid.inject(1);
      upstreams[0].data.destination.index.inject(3);
      upstreams[0].data.data.inject(0xC3);

      upstreams[3].valid.inject(1);
      upstreams[3].data.destination.index.inject(1);
      upstreams[3].data.data.inject(0x3C);

      await clk.nextNegedge;
      upstreams[0].valid.inject(0);
      upstreams[3].valid.inject(0);

      var got3 = false;
      var got1 = false;
      for (var cycle = 0; cycle < 12; cycle++) {
        if (downstreams[3].valid.value == LogicValue.one) {
          expect(downstreams[3].data.data.value.toInt(), 0xC3);
          got3 = true;
        }
        if (downstreams[1].valid.value == LogicValue.one) {
          expect(downstreams[1].data.data.value.toInt(), 0x3C);
          got1 = true;
        }
        if (got3 && got1) {
          break;
        }
        await clk.nextNegedge;
      }
      await Simulator.endSimulation();
      expect(got3, isTrue);
      expect(got1, isTrue);
    });
  });
}
