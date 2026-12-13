// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// noc_router_enhancements_test.dart
// Tests for configurable MeshRouter knobs, VirtualChannelRouter core,
// iSLIP switch allocation, and output-VC class masking.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  group('MeshRouter enhancements', () {
    test('supports YX routing, multi-entry depths, and turn pruning', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');
      final pos = MeshPosition(columns: 3, rows: 3, x: 1, y: 1);

      final upstreams = {
        for (final p in pos.ports)
          p: ReadyAndValidInterface<MeshFlit<Logic>>(
            MeshFlit(
              Logic(width: 8),
              destination: MeshCoordinate(columns: 3, rows: 3),
            ),
          ),
      };
      final downstreams = {
        for (final p in pos.ports)
          p: ReadyAndValidInterface<MeshFlit<Logic>>(
            MeshFlit(
              Logic(width: 8),
              destination: MeshCoordinate(columns: 3, rows: 3),
            ),
          ),
      };

      final dut = ReadyValidMeshRouter<Logic>(
        clk: clk,
        reset: reset,
        position: pos,
        upstreams: upstreams,
        downstreams: downstreams,
        dimensionOrder: DimensionOrder.yx,
        ingressDepth: 2,
        egressDepth: 2,
        arbitrationPolicy: fixedPriorityArbitrationPolicy,
        pruneIllegalTurns: true,
      );
      await dut.build();

      for (final p in pos.ports) {
        upstreams[p]!.valid.put(0);
        upstreams[p]!.data.destination.x.put(1);
        upstreams[p]!.data.destination.y.put(1);
        upstreams[p]!.data.data.put(0);
        downstreams[p]!.ready.put(1);
      }
      reset.put(1);
      unawaited(Simulator.run());
      await clk.nextNegedge;
      await clk.nextNegedge;
      reset.inject(0);

      // Inject at local for (2, 2): under YX, must exit south (not east).
      upstreams[MeshPort.local]!.valid.inject(1);
      upstreams[MeshPort.local]!.data.destination.x.inject(2);
      upstreams[MeshPort.local]!.data.destination.y.inject(2);
      upstreams[MeshPort.local]!.data.data.inject(0xAB);
      await clk.nextNegedge;
      upstreams[MeshPort.local]!.valid.inject(0);

      // Wait for egress at south.
      var sawSouth = false;
      for (var cycle = 0; cycle < 4; cycle++) {
        if (downstreams[MeshPort.south]!.valid.value == LogicValue.one) {
          expect(downstreams[MeshPort.south]!.data.data.value.toInt(), 0xAB);
          expect(downstreams[MeshPort.east]!.valid.value, LogicValue.zero);
          sawSouth = true;
          break;
        }
        await clk.nextNegedge;
      }
      await Simulator.endSimulation();
      expect(sawSouth, isTrue);
    });
  });

  group('VirtualChannelRouter core & knobs', () {
    test('routes with protocol-neutral core, iSLIP, and VC-class masking',
        () async {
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

      // Virtual subnetwork: input VC 0 -> output VC 0 only;
      // input VC 1 -> output VC 1 only.
      final dut = VirtualChannelRouter<Logic>(
        clk: clk,
        reset: reset,
        ingress: ingress,
        take: take,
        creditReturnCounts: creditReturns,
        inputVcCount: 2,
        outputVcCount: 2,
        inputVcDepth: 2,
        maximumOutputVcCredits: [2, 2, 2, 2],
        initialOutputVcCredits: [2, 2, 2, 2],
        routeCandidateGenerator: (data) =>
            mux(data[7], Const(2, width: 2), Const(1, width: 2)),
        outputVcCandidateGenerator: (data, inputPort, inputVc) =>
            Const(1 << inputVc, width: 2),
        isFirst: (data) => Const(1),
        isFinal: (data) => Const(1),
        switchAllocator: VirtualChannelSwitchAllocator.iterativeISlip,
        switchAllocatorIterations: 2,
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

      // Send packet on input 0, VC 1 -> output 0 (MSB=0), must emerge on VC 1.
      // Simultaneously input 1, VC 0 -> output 1 (MSB=1), must emerge on VC 0.
      ingress[0].admit.inject(1);
      ingress[0].request.pool.inject(1);
      ingress[0].request.data.inject(0x34);
      ingress[1].admit.inject(1);
      ingress[1].request.pool.inject(0);
      ingress[1].request.data.inject(0x9A);
      await clk.nextNegedge;
      ingress[0].admit.inject(0);
      ingress[1].admit.inject(0);

      var sawOut0 = false;
      var sawOut1 = false;
      for (var cycle = 0; cycle < 8; cycle++) {
        if (dut.offers[0].valid.value == LogicValue.one) {
          expect(dut.offers[0].request.data.value.toInt(), 0x34);
          expect(dut.offers[0].request.pool.value.toInt(), 1);
          sawOut0 = true;
        }
        if (dut.offers[1].valid.value == LogicValue.one) {
          expect(dut.offers[1].request.data.value.toInt(), 0x9A);
          expect(dut.offers[1].request.pool.value.toInt(), 0);
          sawOut1 = true;
        }
        if (sawOut0 && sawOut1) {
          break;
        }
        await clk.nextNegedge;
      }
      await Simulator.endSimulation();
      expect(sawOut0, isTrue);
      expect(sawOut1, isTrue);
    });
  });
}
