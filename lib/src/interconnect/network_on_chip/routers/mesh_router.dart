// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// mesh_router.dart
// Protocol-neutral buffered XY mesh routing.
//
// 2026 December 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// One independently routed mesh beat with a typed destination and payload.
/// {@category Interconnect}
class MeshFlit<Payload extends Logic> extends LogicStructure
    implements PayloadShapeMetadata {
  /// Destination coordinate.
  MeshCoordinate get destination => elements[0] as MeshCoordinate;

  /// Application data, forwarded unchanged.
  Payload get data => elements[1] as Payload;

  @override
  String get payloadShapeMetadata => 'rohd_hcl.mesh_flit';

  /// Creates a flit in the destination's declared mesh geometry.
  MeshFlit(Payload data, {required MeshCoordinate destination, String? name})
      : super([destination, data], name: name ?? '${data.name}_mesh_flit');

  MeshFlit._clone(MeshFlit<Payload> source, {String? name})
      : super(source.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? source.name);

  @override
  MeshFlit<Payload> clone({String? name}) =>
      MeshFlit<Payload>._clone(this, name: name);
}

/// One parent-driven `admit` action and the typed flit it presents.
/// {@category Interconnect}
typedef MeshRouterIngress<Payload extends Logic> = ({
  Logic admit,
  MeshFlit<Payload> flit,
});

/// Conditions and events for one mesh input port.
///
/// `canAdmit` qualifies the offered `admit` action. `slotReleased` pulses when
/// the ingress slot moves to an egress buffer, not at external delivery.
/// `invalidDestination` reports an offered out-of-range address.
/// {@category Interconnect}
typedef MeshRouterIngressStatus = ({
  Logic canAdmit,
  Logic slotReleased,
  Logic invalidDestination,
});

/// One retained `flit` and its `valid` indication on a mesh output port.
/// {@category Interconnect}
typedef MeshRouterOffer<Payload extends Logic> = ({
  Logic valid,
  MeshFlit<Payload> flit,
});

class _RoutedMeshFlit<Payload extends Logic> extends LogicStructure {
  MeshFlit<Payload> get flit => elements[0] as MeshFlit<Payload>;

  LogicEnum<MeshPort> get port => elements[1] as LogicEnum<MeshPort>;

  _RoutedMeshFlit(MeshFlit<Payload> flit, LogicEnum<MeshPort> port)
      : super([flit, port], name: '${flit.name}_routed');

  _RoutedMeshFlit._clone(_RoutedMeshFlit<Payload> source, {String? name})
      : super(source.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? source.name);

  @override
  _RoutedMeshFlit<Payload> clone({String? name}) =>
      _RoutedMeshFlit<Payload>._clone(this, name: name);
}

String _meshRouterDefinitionPrefix(
  String base,
  MeshPosition position,
  DimensionOrder dimensionOrder,
  int ingressDepth,
  int egressDepth,
  ArbitrationPolicy arbitrationPolicy,
  bool pruneIllegalTurns,
) {
  final orderTag =
      dimensionOrder == DimensionOrder.xy ? '' : '${dimensionOrder.name}_';
  final depthTag = ingressDepth == 1 && egressDepth == 1
      ? ''
      : 'D${ingressDepth}_${egressDepth}_';
  final policyTag =
      arbitrationPolicy.identity == roundRobinArbitrationPolicy.identity
          ? ''
          : '${arbitrationPolicy.identity}_';
  final pruneTag = pruneIllegalTurns ? 'pruned_' : '';
  return '${base}_${position.columns}x${position.rows}_'
      'X${position.x}_Y${position.y}_'
      '$orderTag$depthTag$policyTag$pruneTag';
}

/// A protocol-neutral router for independently routed beats on a 2-D mesh.
///
/// Each physical port has an ingress queue of depth [ingressDepth] and an
/// egress queue of depth [egressDepth], with full replacement when a retained
/// entry leaves. Dimension-ordered routing ([dimensionOrder], X-then-Y by
/// default) is calculated on admission. Each egress arbitrates using
/// [arbitrationPolicy] (round-robin by default) among ingress heads for that
/// port and advances only when it stores the selected flit. When
/// [pruneIllegalTurns] is true, ingress-to-egress paths forbidden by
/// [dimensionOrder] are omitted from the egress muxes. Distinct egresses can
/// accept concurrently; a blocked ingress head cannot be bypassed by a later
/// flit at the same ingress.
///
/// A flit admitted on edge N can be taken from its egress no earlier than
/// edge N + 2. A stalled offer stays stable until taken. Synchronous reset
/// discards retained flits and suppresses all transfers while asserted.
/// {@category Interconnect}
class MeshRouter<Payload extends Logic> extends Module {
  /// Topology and physical ports of this node.
  final MeshPosition position;

  /// Dimension traversal order used for routing.
  final DimensionOrder dimensionOrder;

  /// Depth of each physical port's ingress queue.
  final int ingressDepth;

  /// Depth of each physical port's egress queue.
  final int egressDepth;

  /// Arbitration policy used by each egress port.
  final ArbitrationPolicy arbitrationPolicy;

  /// Whether illegal dimension-ordered turns are pruned from egress muxes.
  final bool pruneIllegalTurns;

  /// Conditions and observed actions, keyed by [MeshPosition.ports].
  late final Map<MeshPort, MeshRouterIngressStatus> ingressStatus;

  /// Retained egress offers, keyed by [MeshPosition.ports].
  late final Map<MeshPort, MeshRouterOffer<Payload>> offers;

  /// Creates a mesh router driven by independent ingress and egress actions.
  ///
  /// `ingress` and `take` must cover exactly [MeshPosition.ports]. An `admit`
  /// offered without `canAdmit` and a `take` without an offer are not taken.
  MeshRouter({
    required Logic clk,
    required Logic reset,
    required this.position,
    required Map<MeshPort, MeshRouterIngress<Payload>> ingress,
    required Map<MeshPort, Logic> take,
    this.dimensionOrder = DimensionOrder.xy,
    this.ingressDepth = 1,
    this.egressDepth = 1,
    this.arbitrationPolicy = roundRobinArbitrationPolicy,
    this.pruneIllegalTurns = false,
    super.name = 'mesh_router',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            _meshRouterDefinitionPrefix(
              'MeshRouter',
              position,
              dimensionOrder,
              ingressDepth,
              egressDepth,
              arbitrationPolicy,
              pruneIllegalTurns,
            ),
            [
              for (final port in position.ports)
                if (ingress[port] case final action?) action.flit,
            ],
          ),
        ) {
    if (ingressDepth < 1 || egressDepth < 1) {
      throw ArgumentError('ingressDepth and egressDepth must be positive.');
    }
    position
      ..validatePorts(ingress.keys, 'ingress')
      ..validatePorts(take.keys, 'take');
    final flits = ingress.values.map((action) => action.flit).toList();
    if (flits.any((flit) =>
        flit.destination.columns != position.columns ||
        flit.destination.rows != position.rows)) {
      throw ArgumentError('Ingress destinations must use the router geometry.');
    }
    if (!rohdPayloadsCompatible(flits, ignoreConstantNames: true)) {
      throw ArgumentError('Mesh ingress flit schemas must be compatible.');
    }
    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);
    final here = MeshCoordinate(columns: position.columns, rows: position.rows);
    here.x <= Const(position.x, width: here.x.width);
    here.y <= Const(position.y, width: here.y.width);
    final ports = position.ports;
    final dequeue = {
      for (final port in ports)
        port: Logic(name: '${name}_${port.name}_dequeue'),
    };
    final queues = <MeshPort, StorageQueue<_RoutedMeshFlit<Payload>>>{};
    final status = <MeshPort, MeshRouterIngressStatus>{};
    for (final port in ports) {
      final input = ingress[port]!;
      final admit = addInput('admit_${port.name}', input.admit);
      final flit = addTypedInput('ingress_${port.name}', input.flit);
      final route = DimensionOrderedRouteComputer(
        current: here,
        destination: flit.destination,
        order: dimensionOrder,
        name: '${name}_${port.name}_route',
      );
      final routed = _RoutedMeshFlit(flit.cloneTyped(), route.port.clone());
      routed.flit <= flit;
      routed.port <= route.port;
      final eligible = ~route.invalidCoordinate & ~rst;
      final queue = StorageQueue<_RoutedMeshFlit<Payload>>(
        clk: clock,
        reset: rst,
        enqueue: admit & eligible,
        enqueueData: routed,
        dequeue: dequeue[port]!,
        storageDepth: ingressDepth,
        outputBufferDepth: 0,
        name: '${name}_${port.name}_input',
      );
      queues[port] = queue;
      status[port] = (
        canAdmit: addOutput('canAdmit_${port.name}')
          ..gets(eligible & queue.canEnqueue),
        slotReleased: addOutput('slotReleased_${port.name}')
          ..gets(dequeue[port]!),
        invalidDestination: addOutput('invalidDestination_${port.name}')
          ..gets(admit & route.invalidCoordinate & ~rst),
      );
    }
    ingressStatus = Map.unmodifiable(status);

    final acceptedByInput = {for (final port in ports) port: <Logic>[]};
    final outputs = <MeshPort, MeshRouterOffer<Payload>>{};
    for (final outPort in ports) {
      final takeOutput = addInput('take_${outPort.name}', take[outPort]!);
      final eligibleInputs = [
        for (final inPort in ports)
          if (!pruneIllegalTurns ||
              dimensionOrderedTurnAllowed(inPort, outPort,
                  order: dimensionOrder))
            inPort,
      ];
      final service = Logic(name: '${name}_${outPort.name}_service');
      final arbiter = PolicyMuxCoreFunctor<MeshFlit<Payload>>(
        inputCount: eligibleInputs.length,
        policy: arbitrationPolicy,
      );
      final selected = arbiter.construct(
        PolicyMuxCoreRequest(
          clk: clock,
          reset: rst,
          payloads: [
            for (final inPort in eligibleInputs) queues[inPort]!.head.flit,
          ],
          requests: [
            for (final inPort in eligibleInputs)
              queues[inPort]!.headValid & queues[inPort]!.head.port.eq(outPort),
          ],
          service: service,
        ),
        name: '${name}_${outPort.name}_select',
      );
      final queue = StorageQueue<MeshFlit<Payload>>(
        clk: clock,
        reset: rst,
        enqueue: selected.accepted,
        enqueueData: selected.selectedData,
        dequeue: takeOutput & ~rst,
        storageDepth: egressDepth,
        outputBufferDepth: 0,
        name: '${name}_${outPort.name}_output',
      );
      service <= queue.canEnqueue & ~rst;
      for (final (idx, inPort) in eligibleInputs.indexed) {
        acceptedByInput[inPort]!.add(selected.acceptedGrant[idx]);
      }
      outputs[outPort] = (
        valid: addOutput('offerValid_${outPort.name}')
          ..gets(queue.headValid & ~rst),
        flit: addTypedPayloadOutput(this, 'egress_${outPort.name}', queue.head)
          ..gets(queue.head),
      );
    }
    offers = Map.unmodifiable(outputs);
    for (final port in ports) {
      final grants = acceptedByInput[port]!;
      dequeue[port]! <= (grants.isEmpty ? Const(0) : grants.rconcat().or());
    }
  }
}
