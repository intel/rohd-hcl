// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// mesh_route_computer.dart
// Turn-model, adaptive, and lookahead route computers for 2-D meshes.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/interconnect/network_on_chip/routing/dimension_ordered_route_computer.dart';

/// Routing algorithm for a 2-D rectangular mesh.
/// {@category Interconnect}
enum MeshRoutingAlgorithm {
  /// Deterministic X-then-Y dimension-ordered routing.
  xy,

  /// Deterministic Y-then-X dimension-ordered routing.
  yx,

  /// Glass & Ni West-First turn model (must travel West first when `dx < 0`).
  westFirst,

  /// Glass & Ni North-Last turn model (may travel North only when `dx == 0`).
  northLast,

  /// Chiu Odd-Even minimal adaptive turn model.
  oddEven,

  /// Unconstrained minimal adaptive routing (requires escape VCs for deadlock
  /// freedom).
  minimalAdaptive,
}

/// Computes a bitmask of legal next [MeshPort] candidates for a 2-D mesh.
///
/// Bit `port.index` of [candidateMask] is asserted when `port` is a legal
/// minimal next hop under [algorithm]. When [invalidCoordinate] is asserted,
/// [candidateMask] is all zeros.
/// {@category Interconnect}
class MeshRouteCandidateComputer extends Module {
  /// Selected mesh routing algorithm.
  final MeshRoutingAlgorithm algorithm;

  /// One bit per [MeshPort] in canonical enum order.
  Logic get candidateMask => output('candidateMask');

  /// Either the current coordinate or destination is outside the mesh.
  Logic get invalidCoordinate => output('invalidCoordinate');

  /// Creates a combinational candidate-mask route computer.
  MeshRouteCandidateComputer({
    required MeshCoordinate current,
    required MeshCoordinate destination,
    this.algorithm = MeshRoutingAlgorithm.xy,
    super.name = 'mesh_route_candidate_computer',
  }) : super(
          definitionName: 'MeshRouteCandidateComputer_'
              '${current.columns}x${current.rows}_${algorithm.name}',
        ) {
    if (!sameRohdPayloadShape(current, destination,
        ignoreConstantNames: true)) {
      throw ArgumentError(
          'Current and destination must use the same geometry.');
    }
    final from = addTypedInput('current', current);
    final to = addTypedInput('destination', destination);
    addOutput('candidateMask', width: MeshPort.values.length);
    addOutput('invalidCoordinate');

    Logic inRange(Logic coordinate, int extent) {
      final width = coordinate.width + 1;
      return coordinate.zeroExtend(width).lt(Const(extent, width: width));
    }

    final valid = inRange(from.x, from.columns) &
        inRange(from.y, from.rows) &
        inRange(to.x, to.columns) &
        inRange(to.y, to.rows);
    invalidCoordinate <= ~valid;

    final goWest = to.x.lt(from.x);
    final goEast = from.x.lt(to.x);
    final sameX = to.x.eq(from.x);
    final goNorth = to.y.lt(from.y);
    final goSouth = from.y.lt(to.y);
    final sameY = to.y.eq(from.y);
    final atLocal = sameX & sameY;
    final fromXOdd = from.x[0];
    final fromXEven = ~fromXOdd;

    final allowLocal = atLocal;
    late final Logic allowNorth;
    late final Logic allowEast;
    late final Logic allowSouth;
    late final Logic allowWest;

    switch (algorithm) {
      case MeshRoutingAlgorithm.xy:
        allowWest = goWest;
        allowEast = goEast;
        allowNorth = sameX & goNorth;
        allowSouth = sameX & goSouth;
      case MeshRoutingAlgorithm.yx:
        allowNorth = goNorth;
        allowSouth = goSouth;
        allowWest = sameY & goWest;
        allowEast = sameY & goEast;
      case MeshRoutingAlgorithm.westFirst:
        allowWest = goWest;
        allowEast = goEast;
        allowNorth = ~goWest & goNorth;
        allowSouth = ~goWest & goSouth;
      case MeshRoutingAlgorithm.northLast:
        allowWest = goWest;
        allowEast = goEast;
        allowSouth = goSouth;
        allowNorth = sameX & goNorth;
      case MeshRoutingAlgorithm.oddEven:
        allowEast = goEast;
        allowWest = goWest & (sameY | fromXEven);
        allowNorth = goNorth & (sameX | goWest | (goEast & fromXOdd));
        allowSouth = goSouth & (sameX | goWest | (goEast & fromXOdd));
      case MeshRoutingAlgorithm.minimalAdaptive:
        allowWest = goWest;
        allowEast = goEast;
        allowNorth = goNorth;
        allowSouth = goSouth;
    }

    final bits = [
      for (final port in MeshPort.values)
        valid &
            switch (port) {
              MeshPort.local => allowLocal,
              MeshPort.north => allowNorth,
              MeshPort.east => allowEast,
              MeshPort.south => allowSouth,
              MeshPort.west => allowWest,
            },
    ];
    candidateMask <= bits.rconcat();
  }
}

/// Computes both the current-hop and next-hop (lookahead) [MeshPort] for
/// dimension-ordered routing.
///
/// The lookahead port [nextPort] is the route that the downstream neighbor
/// selected by [port] will take, allowing the downstream router to bypass
/// route computation on the critical path. When [port] is [MeshPort.local],
/// [nextPort] is also [MeshPort.local].
/// {@category Interconnect}
class LookaheadRouteComputer extends Module {
  /// Dimension traversal order.
  final DimensionOrder order;

  /// Selected outgoing port at the current router.
  late final LogicEnum<MeshPort> port;

  /// Precomputed outgoing port at the next-hop router.
  late final LogicEnum<MeshPort> nextPort;

  /// Either the current coordinate or destination is outside the mesh.
  Logic get invalidCoordinate => output('invalidCoordinate');

  /// Creates a combinational lookahead route computer.
  LookaheadRouteComputer({
    required MeshCoordinate current,
    required MeshCoordinate destination,
    this.order = DimensionOrder.xy,
    super.name = 'lookahead_route_computer',
  }) : super(
          definitionName: 'LookaheadRouteComputer_'
              '${current.columns}x${current.rows}_${order.name}',
        ) {
    if (!sameRohdPayloadShape(current, destination,
        ignoreConstantNames: true)) {
      throw ArgumentError(
          'Current and destination must use the same geometry.');
    }
    final from = addTypedInput('current', current);
    final to = addTypedInput('destination', destination);
    port = addTypedOutput('port', LogicEnum(MeshPort.values).clone);
    nextPort = addTypedOutput('nextPort', LogicEnum(MeshPort.values).clone);
    addOutput('invalidCoordinate');

    final firstHop = DimensionOrderedRouteComputer(
      current: from,
      destination: to,
      order: order,
      name: '${name}_first_hop',
    );
    port <= firstHop.port;
    invalidCoordinate <= firstHop.invalidCoordinate;

    final nextCoord = MeshCoordinate(
      columns: from.columns,
      rows: from.rows,
      name: '${name}_next_coord',
    );
    final oneX = Const(1, width: from.x.width);
    final oneY = Const(1, width: from.y.width);
    nextCoord.x <=
        mux(
          firstHop.port.eq(MeshPort.east),
          from.x + oneX,
          mux(firstHop.port.eq(MeshPort.west), from.x - oneX, from.x),
        );
    nextCoord.y <=
        mux(
          firstHop.port.eq(MeshPort.south),
          from.y + oneY,
          mux(firstHop.port.eq(MeshPort.north), from.y - oneY, from.y),
        );

    final secondHop = DimensionOrderedRouteComputer(
      current: nextCoord,
      destination: to,
      order: order,
      name: '${name}_second_hop',
    );
    nextPort <=
        mux(
          firstHop.invalidCoordinate | firstHop.port.eq(MeshPort.local),
          Const(MeshPort.local.index, width: nextPort.width),
          secondHop.port,
        );
  }
}
