// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// noc_packetization_and_ni_test.dart
// Tests for NocPacketizer/NocDepacketizer, FlitWidthDownsizer/FlitWidthUpsizer,
// and AxiStreamMeshIngressBridge/AxiStreamMeshEgressBridge over a 2x2 mesh.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  group('NocPacketizer and NocDepacketizer', () {
    test('round-trips a 3-flit packet with head/body/tail framing', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');

      NocPacket<MeshCoordinate, Logic> makePacket(String name) => NocPacket(
            header: MeshCoordinate(columns: 4, rows: 4),
            payload: TypedLogicArray<Logic, LogicValue>(
              [3],
              ({name}) => Logic(name: name ?? 'flit', width: 8),
              name: '${name}_payload',
            ),
            name: name,
          );

      final pktIn = ReadyAndValidInterface(makePacket('pkt_in'));
      final flitMid = ReadyAndValidInterface(
        NocFlit<MeshCoordinate, Logic>(
          header: MeshCoordinate(columns: 4, rows: 4),
          data: Logic(width: 8),
        ),
      );
      final pktOut = ReadyAndValidInterface(makePacket('pkt_out'));

      final pack = ReadyValidNocPacketizer(
        name: 'external_packetizer_instance',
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
      expect(
          pack.definitionName,
          'ReadyValidNocPacketizer_F3_W${pktIn.data.width}'
          '_W${flitMid.data.width}');
      expect(pack.dumpSystemVerilog(),
          isNot(contains('external_packetizer_instance')));

      pktIn.valid.put(0);
      pktIn.data.header.x.put(0);
      pktIn.data.header.y.put(0);
      for (var i = 0; i < 3; i++) {
        pktIn.data.payload.elements[i].put(0);
      }
      pktOut.ready.put(1);
      reset.put(1);
      unawaited(Simulator.run());
      await clk.nextNegedge;
      await clk.nextNegedge;
      reset.inject(0);

      // Drive one 3-flit packet destined for (2, 3) with [0x11, 0x22, 0x33].
      pktIn.valid.inject(1);
      pktIn.data.header.x.inject(2);
      pktIn.data.header.y.inject(3);
      pktIn.data.payload.elements[0].inject(0x11);
      pktIn.data.payload.elements[1].inject(0x22);
      pktIn.data.payload.elements[2].inject(0x33);
      await clk.nextNegedge;
      pktIn.valid.inject(0);

      final observedTypes = <int>[];
      var receivedPacket = false;
      for (var cycle = 0; cycle < 10; cycle++) {
        if (flitMid.valid.value == LogicValue.one &&
            flitMid.ready.value == LogicValue.one) {
          observedTypes.add(flitMid.data.flitType.value.toInt());
        }
        if (pktOut.valid.value == LogicValue.one) {
          expect(pktOut.data.header.x.value.toInt(), 2);
          expect(pktOut.data.header.y.value.toInt(), 3);
          expect(pktOut.data.payload.elements[0].value.toInt(), 0x11);
          expect(pktOut.data.payload.elements[1].value.toInt(), 0x22);
          expect(pktOut.data.payload.elements[2].value.toInt(), 0x33);
          expect(depack.framingError.value, LogicValue.zero);
          receivedPacket = true;
          break;
        }
        await clk.nextNegedge;
      }
      await Simulator.endSimulation();

      expect(observedTypes, [
        FlitType.head.index,
        FlitType.body.index,
        FlitType.tail.index,
      ]);
      expect(receivedPacket, isTrue);
    });
  });

  group('FlitWidthDownsizer and FlitWidthUpsizer', () {
    test('downsizes wide 2x8b frame to 8b and upsizes back preserving last',
        () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');

      Frame<TypedLogicArray<Logic, LogicValue>> makeWide(String name) => Frame(
            TypedLogicArray<Logic, LogicValue>(
              [2],
              ({name}) => Logic(name: name ?? 'lane', width: 8),
              name: '${name}_lanes',
            ),
            name: name,
          );

      final wideIn = ReadyAndValidInterface(makeWide('wide_in'));
      final narrowMid = ReadyAndValidInterface(Frame(Logic(width: 8)));
      final wideOut = ReadyAndValidInterface(makeWide('wide_out'));

      final down = ReadyValidFlitWidthDownsizer(
        clk: clk,
        reset: reset,
        upstream: wideIn,
        downstream: narrowMid,
      );
      final up = ReadyValidFlitWidthUpsizer(
        clk: clk,
        reset: reset,
        upstream: narrowMid,
        downstream: wideOut,
      );
      await down.build();
      await up.build();

      wideIn.valid.put(0);
      wideIn.data.last.put(0);
      wideIn.data.data.elements[0].put(0);
      wideIn.data.data.elements[1].put(0);
      wideOut.ready.put(1);
      reset.put(1);
      unawaited(Simulator.run());
      await clk.nextNegedge;
      await clk.nextNegedge;
      reset.inject(0);

      // Send wide beat [0xAA, 0xBB] with last = 1.
      wideIn.valid.inject(1);
      wideIn.data.last.inject(1);
      wideIn.data.data.elements[0].inject(0xAA);
      wideIn.data.data.elements[1].inject(0xBB);
      await clk.nextNegedge;
      wideIn.valid.inject(0);

      final narrowBeats = <(int, int)>[];
      var gotWide = false;
      for (var cycle = 0; cycle < 10; cycle++) {
        if (narrowMid.valid.value == LogicValue.one &&
            narrowMid.ready.value == LogicValue.one) {
          narrowBeats.add((
            narrowMid.data.data.value.toInt(),
            narrowMid.data.last.value.toInt(),
          ));
        }
        if (wideOut.valid.value == LogicValue.one) {
          expect(wideOut.data.data.elements[0].value.toInt(), 0xAA);
          expect(wideOut.data.data.elements[1].value.toInt(), 0xBB);
          expect(wideOut.data.last.value.toInt(), 1);
          gotWide = true;
          break;
        }
        await clk.nextNegedge;
      }
      await Simulator.endSimulation();

      expect(narrowBeats, [(0xAA, 0), (0xBB, 1)]);
      expect(gotWide, isTrue);
    });
  });

  group('AXI4-Stream Mesh Network Interface', () {
    test('bridges AXI4-Stream beats across a 2x2 ReadyValidMeshNetwork',
        () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');
      const cols = 2;
      const rows = 2;

      MeshFlit<AxiStreamFlitPayload> makeFlit() => MeshFlit(
            AxiStreamFlitPayload(dataWidth: 16, idWidth: 4),
            destination: MeshCoordinate(columns: cols, rows: rows),
          );

      final meshIn = [
        for (var y = 0; y < rows; y++)
          [for (var x = 0; x < cols; x++) ReadyAndValidInterface(makeFlit())],
      ];
      final meshOut = [
        for (var y = 0; y < rows; y++)
          [for (var x = 0; x < cols; x++) ReadyAndValidInterface(makeFlit())],
      ];

      final axisIn = Axi4StreamInterface(dataWidth: 16, destWidth: 4);
      final axisOut = Axi4StreamInterface(dataWidth: 16, destWidth: 4);

      final txBridge = AxiStreamMeshIngressBridge(
        upstream: axisIn,
        downstream: meshIn[0][0],
        destinationTable: [
          RouteTableEntry.range(start: 0, end: 0, outputPort: 0),
          RouteTableEntry.range(start: 1, end: 1, outputPort: 1),
          RouteTableEntry.range(start: 2, end: 2, outputPort: 2),
          RouteTableEntry.range(start: 3, end: 3, outputPort: 3),
        ],
      );
      final mesh = ReadyValidMeshNetwork<AxiStreamFlitPayload>(
        clk: clk,
        reset: reset,
        columns: cols,
        rows: rows,
        upstreams: meshIn,
        downstreams: meshOut,
      );
      final rxBridge = AxiStreamMeshEgressBridge(
        upstream: meshOut[1][1],
        downstream: axisOut,
      );
      await txBridge.build();
      await mesh.build();
      await rxBridge.build();

      // Idle unused mesh ports.
      for (var y = 0; y < rows; y++) {
        for (var x = 0; x < cols; x++) {
          if (!(x == 0 && y == 0)) {
            meshIn[y][x].valid.put(0);
            meshIn[y][x].data.destination.x.put(x);
            meshIn[y][x].data.destination.y.put(y);
            meshIn[y][x].data.data.data.put(0);
            meshIn[y][x].data.data.strb.put(0);
            meshIn[y][x].data.data.keep.put(0);
            meshIn[y][x].data.data.last.put(0);
            meshIn[y][x].data.data.id!.put(0);
          }
          if (!(x == 1 && y == 1)) {
            meshOut[y][x].ready.put(1);
          }
        }
      }
      axisIn.valid.put(0);
      axisIn.data.put(0);
      axisIn.strb.put(0x3);
      axisIn.keep.put(0x3);
      axisIn.last.put(0);
      axisIn.id!.put(0);
      axisIn.dest!.put(0);
      axisOut.ready.put(1);

      reset.put(1);
      unawaited(Simulator.run());
      await clk.nextNegedge;
      await clk.nextNegedge;
      reset.inject(0);

      // First verify unmapped TDEST (e.g. 9) is flagged and backpressured.
      axisIn.valid.inject(1);
      axisIn.dest!.inject(9);
      await clk.nextNegedge;
      expect(txBridge.unmappedDest.value, LogicValue.one);
      expect(axisIn.ready.value, LogicValue.zero);

      // Now send a valid AXI-Stream beat to node 3 = (x=1, y=1).
      axisIn.dest!.inject(3);
      axisIn.data.inject(0xCAFE);
      axisIn.id!.inject(5);
      axisIn.last.inject(1);
      await clk.nextNegedge;
      axisIn.valid.inject(0);

      var delivered = false;
      for (var cycle = 0; cycle < 12; cycle++) {
        if (axisOut.valid.value == LogicValue.one) {
          expect(axisOut.data.value.toInt(), 0xCAFE);
          expect(axisOut.id!.value.toInt(), 5);
          expect(axisOut.last.value.toInt(), 1);
          expect(axisOut.dest!.value.toInt(), 3);
          delivered = true;
          break;
        }
        await clk.nextNegedge;
      }
      await Simulator.endSimulation();
      expect(delivered, isTrue);
    });
  });
}
