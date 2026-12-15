// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// dimension_ordered_route_computer.dart
// Typed dimension-ordered routing for a rectangular mesh.
//
// 2026 December 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';

/// Physical ports of a two-dimensional mesh, in canonical port order.
///
/// The origin is at the northwest corner. X increases to the east and Y
/// increases to the south.
/// {@category Interconnect}
enum MeshPort {
  /// The attached endpoint.
  local,

  /// The neighbor at Y - 1.
  north,

  /// The neighbor at X + 1.
  east,

  /// The neighbor at Y + 1.
  south,

  /// The neighbor at X - 1.
  west,
}

/// Construction-time position of a router in a rectangular mesh.
/// {@category Interconnect}
class MeshPosition {
  /// Number of X coordinates.
  final int columns;

  /// Number of Y coordinates.
  final int rows;

  /// This router's zero-based column.
  final int x;

  /// This router's zero-based row.
  final int y;

  /// Local and physically present neighbor ports, in [MeshPort] order.
  late final List<MeshPort> ports;

  /// Creates a position, rejecting coordinates outside the mesh.
  MeshPosition({
    required this.columns,
    required this.rows,
    required this.x,
    required this.y,
  }) {
    if (x < 0 || x >= columns || y < 0 || y >= rows) {
      throw ArgumentError(
          'Position ($x, $y) must be inside a positive ${columns}x$rows mesh.');
    }
    ports = List.unmodifiable(MeshPort.values.where((port) => switch (port) {
          MeshPort.local => true,
          MeshPort.north => y > 0,
          MeshPort.east => x < columns - 1,
          MeshPort.south => y < rows - 1,
          MeshPort.west => x > 0,
        }));
  }

  /// Requires exactly the local and physically present neighbor ports.
  void validatePorts(Iterable<MeshPort> provided, String argument) {
    if (provided.length != ports.length ||
        !provided.toSet().containsAll(ports)) {
      throw ArgumentError.value(provided, argument, 'Expected exactly $ports.');
    }
  }
}

/// A hardware coordinate with the declared bounds of its rectangular mesh.
///
/// Fields are unsigned and at least one bit wide. Spare encodings are not
/// legal positions. Equal packed width does not make different bounds
/// compatible.
/// {@category Interconnect}
class MeshCoordinate extends LogicStructure implements PayloadShapeMetadata {
  /// Number of X coordinates.
  final int columns;

  /// Number of Y coordinates.
  final int rows;

  /// Zero-based column.
  Logic get x => elements[0];

  /// Zero-based row.
  Logic get y => elements[1];

  @override
  String get payloadShapeMetadata => 'rohd_hcl.mesh_coordinate.$columns.$rows';

  static int _width(int count, String axis) {
    if (count < 1) {
      throw ArgumentError.value(count, axis, 'Must be positive.');
    }
    return max(1, (count - 1).bitLength);
  }

  /// Creates a coordinate schema for the specified mesh geometry.
  MeshCoordinate({
    required this.columns,
    required this.rows,
    String name = 'mesh_coordinate',
  }) : super([
          Logic(name: 'x', width: _width(columns, 'columns')),
          Logic(name: 'y', width: _width(rows, 'rows')),
        ], name: name);

  MeshCoordinate._clone(MeshCoordinate source, {String? name})
      : columns = source.columns,
        rows = source.rows,
        super(source.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? source.name);

  @override
  MeshCoordinate clone({String? name}) =>
      MeshCoordinate._clone(this, name: name);
}

/// Dimension traversal order for deterministic mesh routing.
/// {@category Interconnect}
enum DimensionOrder {
  /// Route along X first, then Y.
  xy,

  /// Route along Y first, then X.
  yx,
}

/// Returns whether a turn from [from] to [to] is legal under [order]
/// dimension-ordered routing.
///
/// Reversing back out the same neighbor port is never allowed. Once a packet
/// enters along the second dimension, turning back into the first dimension is
/// forbidden (for example, `north`/`south` to `east`/`west` in XY order).
/// {@category Interconnect}
bool dimensionOrderedTurnAllowed(
  MeshPort from,
  MeshPort to, {
  DimensionOrder order = DimensionOrder.xy,
  bool allowLocalLoopback = true,
}) {
  if (from == MeshPort.local && to == MeshPort.local) {
    return allowLocalLoopback;
  }
  if (from == to) {
    return false;
  }
  if (from == MeshPort.local || to == MeshPort.local) {
    return true;
  }
  final fromIsY = from == MeshPort.north || from == MeshPort.south;
  final toIsX = to == MeshPort.east || to == MeshPort.west;
  final fromIsX = from == MeshPort.east || from == MeshPort.west;
  final toIsY = to == MeshPort.north || to == MeshPort.south;
  return switch (order) {
    DimensionOrder.xy => !(fromIsY && toIsX),
    DimensionOrder.yx => !(fromIsX && toIsY),
  };
}

/// Computes the next port for a deterministic dimension-ordered mesh route.
///
/// Moves along [order] (`X` then `Y` by default, or `Y` then `X`) and selects
/// local delivery when both coordinates match. Valid coordinates never select a
/// missing neighbor. An out-of-range coordinate asserts [invalidCoordinate];
/// [port] is then not a route. Unknown coordinate bits can make the result
/// indeterminate. This calculation does not provide a network-level deadlock
/// guarantee.
/// {@category Interconnect}
class DimensionOrderedRouteComputer extends Module {
  /// Dimension traversal order.
  final DimensionOrder order;

  /// Selected next port, meaningful when [invalidCoordinate] is low.
  late final LogicEnum<MeshPort> port;

  /// Either the current coordinate or destination is outside the mesh.
  Logic get invalidCoordinate => output('invalidCoordinate');

  /// Creates a combinational route calculation for a shared mesh geometry.
  DimensionOrderedRouteComputer({
    required MeshCoordinate current,
    required MeshCoordinate destination,
    this.order = DimensionOrder.xy,
    super.name = 'dimension_ordered_route_computer',
  }) : super(
          definitionName: 'DimensionOrderedRouteComputer_'
              '${current.columns}x${current.rows}'
              '${order == DimensionOrder.xy ? '' : '_${order.name}'}',
        ) {
    if (!sameRohdPayloadShape(current, destination,
        ignoreConstantNames: true)) {
      throw ArgumentError(
          'Current and destination must use the same geometry.');
    }
    final from = addTypedInput('current', current);
    final to = addTypedInput('destination', destination);
    port = addTypedOutput('port', LogicEnum(MeshPort.values).clone);
    addOutput('invalidCoordinate');

    Logic inRange(Logic coordinate, int extent) {
      final width = coordinate.width + 1;
      return coordinate.zeroExtend(width).lt(Const(extent, width: width));
    }

    invalidCoordinate <=
        ~(inRange(from.x, from.columns) &
            inRange(from.y, from.rows) &
            inRange(to.x, to.columns) &
            inRange(to.y, to.rows));
    Logic encode(MeshPort direction) =>
        Const(direction.index, width: port.width);

    final alongX =
        mux(to.x.lt(from.x), encode(MeshPort.west), encode(MeshPort.east));
    final alongY =
        mux(to.y.lt(from.y), encode(MeshPort.north), encode(MeshPort.south));
    final next = switch (order) {
      DimensionOrder.xy => mux(to.x.neq(from.x), alongX,
          mux(to.y.neq(from.y), alongY, encode(MeshPort.local))),
      DimensionOrder.yx => mux(to.y.neq(from.y), alongY,
          mux(to.x.neq(from.x), alongX, encode(MeshPort.local))),
    };
    port <= mux(invalidCoordinate, encode(MeshPort.local), next);
  }
}
