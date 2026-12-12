// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ring_network.dart
// Protocol-neutral 1-D ring router, ring network generator, and ready/valid
// shell with optional bubble flow control.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// One independently routed 1-D ring beat with a typed destination and payload.
/// {@category Interconnect}
class RingFlit<Payload extends Logic> extends LogicStructure
    implements PayloadShapeMetadata {
  /// Destination ring node coordinate.
  RingCoordinate get destination => elements[0] as RingCoordinate;

  /// Application data, forwarded unchanged.
  Payload get data => elements[1] as Payload;

  @override
  String get payloadShapeMetadata => 'rohd_hcl.ring_flit';

  /// Creates a flit in the destination's declared ring size.
  RingFlit(Payload data, {required RingCoordinate destination, String? name})
      : super([destination, data], name: name ?? '${data.name}_ring_flit');

  RingFlit._clone(RingFlit<Payload> source, {String? name})
      : super(source.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? source.name);

  @override
  RingFlit<Payload> clone({String? name}) => RingFlit._clone(this, name: name);
}

/// One parent-driven `admit` action and the typed ring flit it presents.
/// {@category Interconnect}
typedef RingRouterIngress<Payload extends Logic> = ({
  Logic admit,
  RingFlit<Payload> flit,
});

/// Admission, slot-release, and invalid-destination status for one ring port.
/// {@category Interconnect}
typedef RingRouterIngressStatus = ({
  Logic canAdmit,
  Logic slotReleased,
  Logic invalidDestination,
});

/// One retained ring flit offer and its `valid` indication.
/// {@category Interconnect}
typedef RingRouterOffer<Payload extends Logic> = ({
  Logic valid,
  RingFlit<Payload> flit,
});

class _RoutedRingFlit<Payload extends Logic> extends LogicStructure {
  RingFlit<Payload> get flit => elements[0] as RingFlit<Payload>;
  LogicEnum<RingPort> get port => elements[1] as LogicEnum<RingPort>;

  _RoutedRingFlit(RingFlit<Payload> flit, LogicEnum<RingPort> port)
      : super([flit, port], name: '${flit.name}_routed');

  _RoutedRingFlit._clone(_RoutedRingFlit<Payload> source, {String? name})
      : super(source.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? source.name);

  @override
  _RoutedRingFlit<Payload> clone({String? name}) =>
      _RoutedRingFlit._clone(this, name: name);
}

/// A protocol-neutral 1-D ring router (unidirectional or bidirectional).
///
/// When [bubbleFlowControl] is enabled (requires `egressDepth >= 2`), local
/// injection into a ring link requires at least two free slots in the target
/// ring egress queue, maintaining a bubble on the ring to prevent deadlock
/// without virtual channels.
/// {@category Interconnect}
class RingRouter<Payload extends Logic> extends Module {
  /// Position and link configuration of this node on the ring.
  final RingPosition position;

  /// Whether bubble flow control guards local injection onto ring links.
  final bool bubbleFlowControl;

  /// Admission and status signals keyed by [RingPosition.ports].
  late final Map<RingPort, RingRouterIngressStatus> ingressStatus;

  /// Retained egress offers keyed by [RingPosition.ports].
  late final Map<RingPort, RingRouterOffer<Payload>> offers;

  /// Creates a protocol-neutral ring router.
  RingRouter({
    required Logic clk,
    required Logic reset,
    required this.position,
    required Map<RingPort, RingRouterIngress<Payload>> ingress,
    required Map<RingPort, Logic> take,
    int ingressDepth = 1,
    int egressDepth = 2,
    ArbitrationPolicy arbitrationPolicy = roundRobinArbitrationPolicy,
    this.bubbleFlowControl = true,
    super.name = 'ring_router',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'RingRouter_N${position.nodeCount}_I${position.index}_'
            '${position.bidirectional ? 'bi' : 'uni'}_'
            'D${ingressDepth}_${egressDepth}_'
            '${bubbleFlowControl ? 'bubble_' : ''}',
            [
              for (final port in position.ports)
                if (ingress[port] case final action?) action.flit,
            ],
          ),
        ) {
    if (ingressDepth < 1 || egressDepth < 1) {
      throw ArgumentError('ingressDepth and egressDepth must be positive.');
    }
    if (bubbleFlowControl && egressDepth < 2) {
      throw ArgumentError(
          'bubbleFlowControl requires egressDepth >= 2 to maintain a bubble.');
    }
    position
      ..validatePorts(ingress.keys, 'ingress')
      ..validatePorts(take.keys, 'take');

    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);
    final here = RingCoordinate(nodeCount: position.nodeCount);
    here.index <= Const(position.index, width: here.index.width);
    final ports = position.ports;
    final dequeue = {
      for (final port in ports)
        port: Logic(name: '${name}_${port.name}_dequeue'),
    };
    final queues = <RingPort, StorageQueue<_RoutedRingFlit<Payload>>>{};
    final status = <RingPort, RingRouterIngressStatus>{};

    for (final port in ports) {
      final input = ingress[port]!;
      final admit = addInput('admit_${port.name}', input.admit);
      final flit = addTypedInput('ingress_${port.name}', input.flit);
      final route = RingRouteComputer(
        current: here,
        destination: flit.destination,
        bidirectional: position.bidirectional,
        name: '${name}_${port.name}_route',
      );
      final routed = _RoutedRingFlit(flit.cloneTyped(), route.port.clone());
      routed.flit <= flit;
      routed.port <= route.port;
      final eligible = ~route.invalidCoordinate & ~rst;
      final queue = StorageQueue<_RoutedRingFlit<Payload>>(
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
    final outputs = <RingPort, RingRouterOffer<Payload>>{};
    for (final outPort in ports) {
      final takeOutput = addInput('take_${outPort.name}', take[outPort]!);
      final isRingLink = outPort != RingPort.local;
      final bubbleOk = Logic(name: '${name}_${outPort.name}_bubble_ok');
      final service = Logic(name: '${name}_${outPort.name}_service');
      final arbiter = PolicyMuxCoreFunctor<RingFlit<Payload>>(
        inputCount: ports.length,
        policy: arbitrationPolicy,
      );
      final selected = arbiter.construct(
        PolicyMuxCoreRequest(
          clk: clock,
          reset: rst,
          payloads: [for (final inPort in ports) queues[inPort]!.head.flit],
          requests: [
            for (final inPort in ports)
              queues[inPort]!.headValid &
                  queues[inPort]!.head.port.eq(outPort) &
                  ((bubbleFlowControl && isRingLink && inPort == RingPort.local)
                      ? bubbleOk
                      : Const(1)),
          ],
          service: service,
        ),
        name: '${name}_${outPort.name}_select',
      );
      final queue = StorageQueue<RingFlit<Payload>>(
        clk: clock,
        reset: rst,
        enqueue: selected.accepted,
        enqueueData: selected.selectedData,
        dequeue: takeOutput & ~rst,
        storageDepth: egressDepth,
        outputBufferDepth: 0,
        almostFullThreshold:
            (bubbleFlowControl && isRingLink) ? egressDepth - 1 : null,
        name: '${name}_${outPort.name}_output',
      );
      bubbleOk <= ~queue.almostFull;
      service <= queue.canEnqueue & ~rst;
      for (final (idx, inPort) in ports.indexed) {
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

/// A protocol-neutral 1-D ring network composed of [RingRouter] nodes.
/// {@category Interconnect}
class RingNetwork<Payload extends Logic> extends Module {
  /// Number of nodes on the ring.
  final int nodeCount;

  /// Whether both clockwise and counter-clockwise links exist.
  final bool bidirectional;

  /// Local ingress status per node.
  late final List<RingRouterIngressStatus> ingressStatus;

  /// Local retained egress offers per node.
  late final List<RingRouterOffer<Payload>> offers;

  /// Creates a protocol-neutral `nodeCount`-node ring network.
  RingNetwork({
    required Logic clk,
    required Logic reset,
    required this.nodeCount,
    required List<RingRouterIngress<Payload>> ingress,
    required List<Logic> take,
    this.bidirectional = false,
    int ingressDepth = 1,
    int egressDepth = 2,
    ArbitrationPolicy arbitrationPolicy = roundRobinArbitrationPolicy,
    bool bubbleFlowControl = true,
    super.name = 'ring_network',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'RingNetwork_N${nodeCount}_${bidirectional ? 'bi' : 'uni'}_'
            'D${ingressDepth}_${egressDepth}_'
            '${bubbleFlowControl ? 'bubble_' : ''}',
            [for (final endpoint in ingress) endpoint.flit],
          ),
        ) {
    if (nodeCount < 2) {
      throw ArgumentError.value(nodeCount, 'nodeCount', 'Must be at least 2.');
    }
    if (ingress.length != nodeCount || take.length != nodeCount) {
      throw ArgumentError('ingress and take must have length $nodeCount.');
    }
    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);
    final templateFlit = ingress.first.flit;

    final nodeIngress = List.generate(nodeCount, (i) {
      final pos = RingPosition(
        nodeCount: nodeCount,
        index: i,
        bidirectional: bidirectional,
      );
      return <RingPort, RingRouterIngress<Payload>>{
        for (final port in pos.ports)
          if (port == RingPort.local)
            RingPort.local: (
              admit: addInput('admit_$i', ingress[i].admit),
              flit: addTypedInput('ingress_$i', ingress[i].flit),
            )
          else
            port: (
              admit: Logic(name: '${name}_n_${i}_${port.name}_admit'),
              flit: templateFlit.cloneTyped(
                  name: '${name}_n_${i}_${port.name}_flit'),
            ),
      };
    });
    final nodeTake = List.generate(nodeCount, (i) {
      final pos = RingPosition(
        nodeCount: nodeCount,
        index: i,
        bidirectional: bidirectional,
      );
      return <RingPort, Logic>{
        for (final port in pos.ports)
          if (port == RingPort.local)
            RingPort.local: addInput('take_$i', take[i])
          else
            port: Logic(name: '${name}_n_${i}_${port.name}_take'),
      };
    });

    final routers = List.generate(
      nodeCount,
      (i) => RingRouter<Payload>(
        clk: clock,
        reset: rst,
        position: RingPosition(
          nodeCount: nodeCount,
          index: i,
          bidirectional: bidirectional,
        ),
        ingress: nodeIngress[i],
        take: nodeTake[i],
        ingressDepth: ingressDepth,
        egressDepth: egressDepth,
        arbitrationPolicy: arbitrationPolicy,
        bubbleFlowControl: bubbleFlowControl,
        name: '${name}_r_$i',
      ),
    );

    for (var i = 0; i < nodeCount; i++) {
      final cwNext = (i + 1) % nodeCount;
      nodeIngress[cwNext][RingPort.clockwise]!.admit <=
          routers[i].offers[RingPort.clockwise]!.valid;
      nodeIngress[cwNext][RingPort.clockwise]!.flit <=
          routers[i].offers[RingPort.clockwise]!.flit;
      nodeTake[i][RingPort.clockwise]! <=
          routers[cwNext].ingressStatus[RingPort.clockwise]!.canAdmit;

      if (bidirectional) {
        final ccwNext = (i - 1 + nodeCount) % nodeCount;
        nodeIngress[ccwNext][RingPort.counterClockwise]!.admit <=
            routers[i].offers[RingPort.counterClockwise]!.valid;
        nodeIngress[ccwNext][RingPort.counterClockwise]!.flit <=
            routers[i].offers[RingPort.counterClockwise]!.flit;
        nodeTake[i][RingPort.counterClockwise]! <=
            routers[ccwNext].ingressStatus[RingPort.counterClockwise]!.canAdmit;
      }
    }

    ingressStatus = List.unmodifiable([
      for (var i = 0; i < nodeCount; i++)
        (
          canAdmit: addOutput('canAdmit_$i')
            ..gets(routers[i].ingressStatus[RingPort.local]!.canAdmit),
          slotReleased: addOutput('slotReleased_$i')
            ..gets(routers[i].ingressStatus[RingPort.local]!.slotReleased),
          invalidDestination: addOutput('invalidDestination_$i')
            ..gets(
                routers[i].ingressStatus[RingPort.local]!.invalidDestination),
        ),
    ]);

    offers = List.unmodifiable([
      for (var i = 0; i < nodeCount; i++)
        (
          valid: addOutput('offerValid_$i')
            ..gets(routers[i].offers[RingPort.local]!.valid),
          flit: addTypedPayloadOutput(
            this,
            'egress_$i',
            routers[i].offers[RingPort.local]!.flit,
          )..gets(routers[i].offers[RingPort.local]!.flit),
        ),
    ]);
  }
}

/// A ready/valid shell around [RingNetwork] with independent local attachments.
/// {@category Interconnect}
class ReadyValidRingNetwork<Payload extends Logic> extends Module {
  /// Number of nodes on the ring.
  final int nodeCount;

  /// Local ready/valid ingress ports.
  late final List<ReadyValidInterface<RingFlit<Payload>>> upstreams;

  /// Local irrevocable ready/valid egress ports.
  late final List<IrrevocableReadyValidInterface<RingFlit<Payload>>>
      downstreams;

  /// Local ingress status per node.
  late final List<RingRouterIngressStatus> ingressStatus;

  /// Creates a ready/valid `nodeCount`-node ring network.
  ReadyValidRingNetwork({
    required Logic clk,
    required Logic reset,
    required this.nodeCount,
    required List<ReadyValidInterface<RingFlit<Payload>>> upstreams,
    required List<ReadyValidInterface<RingFlit<Payload>>> downstreams,
    bool bidirectional = false,
    int ingressDepth = 1,
    int egressDepth = 2,
    ArbitrationPolicy arbitrationPolicy = roundRobinArbitrationPolicy,
    bool bubbleFlowControl = true,
    super.name = 'ready_valid_ring_network',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'ReadyValidRingNetwork_N$nodeCount'
            '_${bidirectional ? 'bi' : 'uni'}_'
            'D${ingressDepth}_${egressDepth}_'
            '${bubbleFlowControl ? 'bubble_' : ''}',
            [for (final port in upstreams) port.data],
          ),
        ) {
    if (upstreams.length != nodeCount || downstreams.length != nodeCount) {
      throw ArgumentError(
          'upstreams and downstreams must have length $nodeCount.');
    }
    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);

    this.upstreams = List.unmodifiable([
      for (var i = 0; i < nodeCount; i++)
        addPairInterface(
          upstreams[i],
          PairRole.consumer,
          uniquify: (sig) => 'in_${i}_$sig',
        ),
    ]);
    this.downstreams = List.unmodifiable([
      for (var i = 0; i < nodeCount; i++)
        addPairInterfaceFrom(
          IrrevocableReadyValidInterface(downstreams[i].data.cloneTyped()),
          downstreams[i],
          PairRole.provider,
          uniquify: (sig) => 'out_${i}_$sig',
        ),
    ]);

    final ingress = [
      for (var i = 0; i < nodeCount; i++)
        (
          admit: Logic(name: '${name}_${i}_admit'),
          flit: this.upstreams[i].data.cloneTyped(),
        ),
    ];
    final take = [
      for (var i = 0; i < nodeCount; i++) Logic(name: '${name}_${i}_take'),
    ];

    final core = RingNetwork<Payload>(
      clk: clock,
      reset: rst,
      nodeCount: nodeCount,
      ingress: ingress,
      take: take,
      bidirectional: bidirectional,
      ingressDepth: ingressDepth,
      egressDepth: egressDepth,
      arbitrationPolicy: arbitrationPolicy,
      bubbleFlowControl: bubbleFlowControl,
      name: '${name}_core',
    );

    final ingressPolicy = ReadyValidIngressAttachmentPolicy<RingFlit<Payload>>(
      supportsSameCycleReplacement: true,
      storageDepth: ingressDepth,
      coreGatesAccept: true,
    );
    final egressPolicy = ReadyValidEgressAttachmentPolicy<RingFlit<Payload>>(
      coreGatesTransfer: true,
    );

    ingressStatus = List.unmodifiable([
      for (var i = 0; i < nodeCount; i++)
        () {
          final up = this.upstreams[i];
          final st = core.ingressStatus[i];
          final out = core.offers[i];
          ingressPolicy.attach(
            upstream: up,
            canAccept: st.canAdmit,
            accept: ingress[i].admit,
            payload: ingress[i].flit,
          );
          egressPolicy.attach(
            downstream: this.downstreams[i],
            offerValid: out.valid,
            payload: out.flit,
            transfer: take[i],
          );
          return (
            canAdmit: up.ready,
            slotReleased: addOutput('slotReleased_$i')..gets(st.slotReleased),
            invalidDestination: addOutput('invalidDestination_$i')
              ..gets(st.invalidDestination),
          );
        }(),
    ]);
  }
}
