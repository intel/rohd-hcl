// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ring_route_computer.dart
// Typed routing and dateline detection for 1-D rings.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';

/// Physical ports of a 1-D ring router in canonical order.
/// {@category Interconnect}
enum RingPort {
  /// The attached local endpoint.
  local,

  /// Next node at `(index + 1) mod nodeCount`.
  clockwise,

  /// Previous node at `(index - 1) mod nodeCount` (bidirectional rings only).
  counterClockwise,
}

/// Construction-time position of a router on a 1-D ring.
/// {@category Interconnect}
class RingPosition {
  /// Total number of nodes on the ring.
  final int nodeCount;

  /// Zero-based node index.
  final int index;

  /// Whether the ring has both clockwise and counter-clockwise links.
  final bool bidirectional;

  /// Physically present ports on this ring node.
  late final List<RingPort> ports;

  /// Creates a ring position, rejecting invalid node counts or indices.
  RingPosition({
    required this.nodeCount,
    required this.index,
    this.bidirectional = false,
  }) {
    if (nodeCount < 2) {
      throw ArgumentError.value(nodeCount, 'nodeCount', 'Must be at least 2.');
    }
    if (index < 0 || index >= nodeCount) {
      throw ArgumentError(
          'Index $index must be inside a $nodeCount-node ring.');
    }
    ports = List.unmodifiable([
      RingPort.local,
      RingPort.clockwise,
      if (bidirectional) RingPort.counterClockwise,
    ]);
  }

  /// Requires exactly [ports].
  void validatePorts(Iterable<RingPort> provided, String argument) {
    if (provided.length != ports.length ||
        !provided.toSet().containsAll(ports)) {
      throw ArgumentError.value(provided, argument, 'Expected exactly $ports.');
    }
  }
}

/// A hardware node coordinate for a 1-D ring.
/// {@category Interconnect}
class RingCoordinate extends LogicStructure implements PayloadShapeMetadata {
  /// Total number of nodes on the ring.
  final int nodeCount;

  /// Zero-based node index.
  Logic get index => elements[0];

  @override
  String get payloadShapeMetadata => 'rohd_hcl.ring_coordinate.$nodeCount';

  static int _width(int nodeCount) {
    if (nodeCount < 2) {
      throw ArgumentError.value(nodeCount, 'nodeCount', 'Must be at least 2.');
    }
    return max(1, (nodeCount - 1).bitLength);
  }

  /// Creates a ring coordinate schema for [nodeCount] nodes.
  RingCoordinate({
    required this.nodeCount,
    String name = 'ring_coordinate',
  }) : super([Logic(name: 'index', width: _width(nodeCount))], name: name);

  RingCoordinate._clone(RingCoordinate source, {String? name})
      : nodeCount = source.nodeCount,
        super(source.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? source.name);

  @override
  RingCoordinate clone({String? name}) =>
      RingCoordinate._clone(this, name: name);
}

/// Computes the next [RingPort] and dateline-crossing indication on a 1-D ring.
///
/// For unidirectional rings, non-local traffic always advances
/// [RingPort.clockwise]. For bidirectional rings, shortest-path direction is
/// selected (ties break [RingPort.clockwise]). [crossesDateline] asserts when
/// the selected hop wraps across the `nodeCount - 1 <-> 0` boundary, enabling
/// dateline virtual-channel switching to break ring deadlock.
/// {@category Interconnect}
class RingRouteComputer extends Module {
  /// Whether counter-clockwise shortest-path routing is enabled.
  final bool bidirectional;

  /// Selected next port, meaningful when [invalidCoordinate] is low.
  late final LogicEnum<RingPort> port;

  /// Asserted when the selected hop crosses the wraparound dateline.
  Logic get crossesDateline => output('crossesDateline');

  /// Either `current` or `destination` is outside `0 .. nodeCount - 1`.
  Logic get invalidCoordinate => output('invalidCoordinate');

  /// Creates a combinational ring route computer.
  RingRouteComputer({
    required RingCoordinate current,
    required RingCoordinate destination,
    this.bidirectional = false,
    super.name = 'ring_route_computer',
  }) : super(
          definitionName: 'RingRouteComputer_${current.nodeCount}'
              '_${bidirectional ? 'bi' : 'uni'}',
        ) {
    if (!sameRohdPayloadShape(current, destination,
        ignoreConstantNames: true)) {
      throw ArgumentError(
          'Current and destination must use the same ring size.');
    }
    final from = addTypedInput('current', current);
    final to = addTypedInput('destination', destination);
    port = addTypedOutput('port', LogicEnum(RingPort.values).clone);
    addOutput('crossesDateline');
    addOutput('invalidCoordinate');

    final n = from.nodeCount;
    final extWidth = from.index.width + 1;
    final fromExt = from.index.zeroExtend(extWidth);
    final toExt = to.index.zeroExtend(extWidth);
    final nConst = Const(n, width: extWidth);
    final valid = fromExt.lt(nConst) & toExt.lt(nConst);
    invalidCoordinate <= ~valid;

    Logic encode(RingPort direction) =>
        Const(direction.index, width: port.width);

    final sameNode = from.index.eq(to.index);
    late final Logic nextPort;
    if (!bidirectional) {
      nextPort = mux(
        sameNode,
        encode(RingPort.local),
        encode(RingPort.clockwise),
      );
    } else {
      final cwDist = mux(
        toExt.gte(fromExt),
        toExt - fromExt,
        nConst + toExt - fromExt,
      );
      final ccwDist = mux(
        fromExt.gte(toExt),
        fromExt - toExt,
        nConst + fromExt - toExt,
      );
      nextPort = mux(
        sameNode,
        encode(RingPort.local),
        mux(
          cwDist.lte(ccwDist),
          encode(RingPort.clockwise),
          encode(RingPort.counterClockwise),
        ),
      );
    }
    port <= mux(invalidCoordinate, encode(RingPort.local), nextPort);

    final cwWrap = valid &
        port.eq(RingPort.clockwise) &
        fromExt.eq(Const(n - 1, width: extWidth));
    final ccwWrap = valid &
        port.eq(RingPort.counterClockwise) &
        fromExt.eq(Const(0, width: extWidth));
    crossesDateline <= cwWrap | ccwWrap;
  }
}
