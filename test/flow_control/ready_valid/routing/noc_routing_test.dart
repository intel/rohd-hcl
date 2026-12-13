// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// noc_routing_test.dart
// Tests for NoC route computers: DOR (XY/YX), turn models, lookahead, ring,
// and address-table routing.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

int _maskOf(Iterable<MeshPort> ports) {
  var mask = 0;
  for (final port in ports) {
    mask |= 1 << port.index;
  }
  return mask;
}

void main() {
  group('DimensionOrderedRouteComputer', () {
    test('supports XY and YX dimension orders and turn-pruning helper',
        () async {
      final cur = MeshCoordinate(columns: 4, rows: 4);
      final dst = MeshCoordinate(columns: 4, rows: 4);
      final xy = DimensionOrderedRouteComputer(
        current: cur,
        destination: dst,
        name: 'xy_rc',
      );
      final yx = DimensionOrderedRouteComputer(
        current: cur,
        destination: dst,
        order: DimensionOrder.yx,
        name: 'yx_rc',
      );
      await xy.build();
      await yx.build();

      // From (1, 1) to (3, 2): XY goes east, YX goes south.
      cur.x.put(1);
      cur.y.put(1);
      dst.x.put(3);
      dst.y.put(2);
      expect(xy.invalidCoordinate.value.toInt(), 0);
      expect(xy.port.value.toInt(), MeshPort.east.index);
      expect(yx.invalidCoordinate.value.toInt(), 0);
      expect(yx.port.value.toInt(), MeshPort.south.index);

      // Same column (1, 1) to (1, 0): both go north.
      dst.x.put(1);
      dst.y.put(0);
      expect(xy.port.value.toInt(), MeshPort.north.index);
      expect(yx.port.value.toInt(), MeshPort.north.index);

      // Turn-pruning helper checks.
      expect(
        dimensionOrderedTurnAllowed(MeshPort.west, MeshPort.north),
        isTrue,
      );
      expect(
        dimensionOrderedTurnAllowed(MeshPort.north, MeshPort.east),
        isFalse,
      );
      expect(
        dimensionOrderedTurnAllowed(MeshPort.north, MeshPort.east,
            order: DimensionOrder.yx),
        isTrue,
      );
      expect(
        dimensionOrderedTurnAllowed(MeshPort.west, MeshPort.north,
            order: DimensionOrder.yx),
        isFalse,
      );
      expect(
        dimensionOrderedTurnAllowed(MeshPort.east, MeshPort.east),
        isFalse,
      );
      expect(
          dimensionOrderedTurnAllowed(MeshPort.local, MeshPort.local,
              allowLocalLoopback: false),
          isFalse);
    });
  });

  group('MeshRouteCandidateComputer', () {
    test('computes legal candidate masks for all mesh algorithms', () async {
      final cur = MeshCoordinate(columns: 4, rows: 4);
      final dst = MeshCoordinate(columns: 4, rows: 4);
      final duts = {
        for (final algo in MeshRoutingAlgorithm.values)
          algo: MeshRouteCandidateComputer(
            current: cur,
            destination: dst,
            algorithm: algo,
            name: 'rc_${algo.name}',
          ),
      };
      for (final dut in duts.values) {
        await dut.build();
      }

      // Case 1: (2, 2) -> (0, 0) (NW: dx < 0, dy < 0, from.x = 2 even).
      cur.x.put(2);
      cur.y.put(2);
      dst.x.put(0);
      dst.y.put(0);
      expect(duts[MeshRoutingAlgorithm.xy]!.candidateMask.value.toInt(),
          _maskOf([MeshPort.west]));
      expect(duts[MeshRoutingAlgorithm.yx]!.candidateMask.value.toInt(),
          _maskOf([MeshPort.north]));
      expect(duts[MeshRoutingAlgorithm.westFirst]!.candidateMask.value.toInt(),
          _maskOf([MeshPort.west]));
      expect(duts[MeshRoutingAlgorithm.northLast]!.candidateMask.value.toInt(),
          _maskOf([MeshPort.west]));
      expect(duts[MeshRoutingAlgorithm.oddEven]!.candidateMask.value.toInt(),
          _maskOf([MeshPort.west, MeshPort.north]));
      expect(
          duts[MeshRoutingAlgorithm.minimalAdaptive]!
              .candidateMask
              .value
              .toInt(),
          _maskOf([MeshPort.west, MeshPort.north]));

      // Case 2: (1, 2) -> (0, 0) (NW: from.x = 1 odd -> Odd-Even forbids west
      // when dy != 0 so N/S->W never happens in an odd column).
      cur.x.put(1);
      cur.y.put(2);
      expect(duts[MeshRoutingAlgorithm.oddEven]!.candidateMask.value.toInt(),
          _maskOf([MeshPort.north]));

      // Case 3: (1, 1) -> (3, 3) (SE: dx > 0, dy > 0, from.x = 1 odd).
      cur.x.put(1);
      cur.y.put(1);
      dst.x.put(3);
      dst.y.put(3);
      expect(duts[MeshRoutingAlgorithm.westFirst]!.candidateMask.value.toInt(),
          _maskOf([MeshPort.east, MeshPort.south]));
      expect(duts[MeshRoutingAlgorithm.northLast]!.candidateMask.value.toInt(),
          _maskOf([MeshPort.east, MeshPort.south]));
      expect(duts[MeshRoutingAlgorithm.oddEven]!.candidateMask.value.toInt(),
          _maskOf([MeshPort.east, MeshPort.south]));

      // Case 4: (2, 1) -> (3, 3) (SE: from.x = 2 even -> Odd-Even forbids E->S
      // in even column, so only east is offered).
      cur.x.put(2);
      cur.y.put(1);
      expect(duts[MeshRoutingAlgorithm.oddEven]!.candidateMask.value.toInt(),
          _maskOf([MeshPort.east]));

      // Case 5: Local delivery (2, 1) -> (2, 1).
      dst.x.put(2);
      dst.y.put(1);
      for (final dut in duts.values) {
        expect(dut.candidateMask.value.toInt(), _maskOf([MeshPort.local]));
      }
    });
  });

  group('LookaheadRouteComputer', () {
    test('precomputes the exact next-hop port across a 3x3 mesh', () async {
      final cur = MeshCoordinate(columns: 3, rows: 3);
      final dst = MeshCoordinate(columns: 3, rows: 3);
      final la = LookaheadRouteComputer(current: cur, destination: dst);
      await la.build();

      // (0, 0) -> (1, 2) in XY: first hop east to (1, 0), next hop south.
      cur.x.put(0);
      cur.y.put(0);
      dst.x.put(1);
      dst.y.put(2);
      expect(la.invalidCoordinate.value.toInt(), 0);
      expect(la.port.value.toInt(), MeshPort.east.index);
      expect(la.nextPort.value.toInt(), MeshPort.south.index);

      // (1, 0) -> (2, 0) in XY: first hop east to (2, 0), next hop local.
      cur.x.put(1);
      cur.y.put(0);
      dst.x.put(2);
      dst.y.put(0);
      expect(la.port.value.toInt(), MeshPort.east.index);
      expect(la.nextPort.value.toInt(), MeshPort.local.index);

      // (2, 0) -> (2, 0): both local.
      cur.x.put(2);
      expect(la.port.value.toInt(), MeshPort.local.index);
      expect(la.nextPort.value.toInt(), MeshPort.local.index);
    });
  });

  group('RingRouteComputer', () {
    test('routes unidirectional and bidirectional rings with dateline flag',
        () async {
      final cur = RingCoordinate(nodeCount: 4);
      final dst = RingCoordinate(nodeCount: 4);
      final uni = RingRouteComputer(current: cur, destination: dst);
      final bi = RingRouteComputer(
        current: cur,
        destination: dst,
        bidirectional: true,
      );
      await uni.build();
      await bi.build();

      // 0 -> 3: uni goes clockwise (no dateline), bi goes ccw (dateline).
      cur.index.put(0);
      dst.index.put(3);
      expect(uni.port.value.toInt(), RingPort.clockwise.index);
      expect(uni.crossesDateline.value.toInt(), 0);
      expect(bi.port.value.toInt(), RingPort.counterClockwise.index);
      expect(bi.crossesDateline.value.toInt(), 1);

      // 3 -> 0: both go clockwise and cross dateline.
      cur.index.put(3);
      dst.index.put(0);
      expect(uni.port.value.toInt(), RingPort.clockwise.index);
      expect(uni.crossesDateline.value.toInt(), 1);
      expect(bi.port.value.toInt(), RingPort.clockwise.index);
      expect(bi.crossesDateline.value.toInt(), 1);

      // 1 -> 3 (opposite side on 4-node ring): bi breaks tie clockwise.
      cur.index.put(1);
      dst.index.put(3);
      expect(bi.port.value.toInt(), RingPort.clockwise.index);
      expect(bi.crossesDateline.value.toInt(), 0);
    });
  });

  group('TableRouteComputer', () {
    test('maps inclusive ranges and flags misses and overlaps', () async {
      final addr = Logic(width: 8);
      final dut = TableRouteComputer(
        address: addr,
        outputCount: 4,
        entries: [
          RouteTableEntry.range(start: 0x00, end: 0x3F, outputPort: 0),
          RouteTableEntry.range(start: 0x40, end: 0x7F, outputPort: 1),
          RouteTableEntry.range(start: 0x70, end: 0x9F, outputPort: 2),
        ],
      );
      await dut.build();

      addr.put(0x10);
      expect(dut.outputPort.value.toInt(), 0);
      expect(dut.outputMask.value.toInt(), 1 << 0);
      expect(dut.noMatch.value.toInt(), 0);
      expect(dut.multipleMatch.value.toInt(), 0);

      // Overlap between entry 1 and entry 2 at 0x75.
      addr.put(0x75);
      expect(dut.outputPort.value.toInt(), 1);
      expect(dut.outputMask.value.toInt(), (1 << 1) | (1 << 2));
      expect(dut.noMatch.value.toInt(), 0);
      expect(dut.multipleMatch.value.toInt(), 1);

      // Unmapped address 0xC0.
      addr.put(0xC0);
      expect(dut.outputMask.value.toInt(), 0);
      expect(dut.noMatch.value.toInt(), 1);
      expect(dut.multipleMatch.value.toInt(), 0);
    });
  });
}
