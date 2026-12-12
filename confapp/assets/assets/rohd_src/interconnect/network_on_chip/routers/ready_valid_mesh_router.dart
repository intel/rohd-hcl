// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_mesh_router.dart
// Ready/valid ingress and egress around the mesh router core.
//
// 2026 December 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

String _rvMeshDefPrefix(
  MeshPosition position,
  DimensionOrder dimensionOrder,
  int ingressDepth,
  int egressDepth,
  ArbitrationPolicy arbitrationPolicy,
  bool pruneIllegalTurns,
) {
  final orderTag = dimensionOrder == DimensionOrder.xy ? '' : 'yx_';
  final depthTag = ingressDepth == 1 && egressDepth == 1
      ? ''
      : 'D${ingressDepth}_${egressDepth}_';
  final policyTag =
      arbitrationPolicy.identity == roundRobinArbitrationPolicy.identity
          ? ''
          : '${arbitrationPolicy.identity}_';
  final pruneTag = pruneIllegalTurns ? 'pruned_' : '';
  return 'ReadyValidMeshRouter_${position.columns}x${position.rows}_'
      'X${position.x}_Y${position.y}_'
      '$orderTag$depthTag$policyTag$pruneTag';
}

/// A ready/valid shell around a [MeshRouter] with independent attachments.
///
/// Ingress providers must present the flit and valid without waiting for
/// ready. Invalid destinations are reported and not accepted. The router
/// retains each stalled egress offer until accepted or reset. Each physical
/// port is same-clock and routes independent beats, not locked packets.
/// {@category Interconnect}
class ReadyValidMeshRouter<Payload extends Logic> extends Module {
  /// Topology and physical ports of this node.
  final MeshPosition position;

  /// Ready/valid ingress ports, keyed by [MeshPosition.ports].
  late final Map<MeshPort, ReadyValidInterface<MeshFlit<Payload>>> upstreams;

  /// Irrevocable egress ports, keyed by [MeshPosition.ports].
  late final Map<MeshPort, IrrevocableReadyValidInterface<MeshFlit<Payload>>>
      downstreams;

  /// Admission, slot release, and invalid destination for each ingress.
  late final Map<MeshPort, MeshRouterIngressStatus> ingressStatus;

  /// Creates a router with ready/valid on both sides.
  ReadyValidMeshRouter({
    required Logic clk,
    required Logic reset,
    required this.position,
    required Map<MeshPort, ReadyValidInterface<MeshFlit<Payload>>> upstreams,
    required Map<MeshPort, ReadyValidInterface<MeshFlit<Payload>>> downstreams,
    DimensionOrder dimensionOrder = DimensionOrder.xy,
    int ingressDepth = 1,
    int egressDepth = 1,
    ArbitrationPolicy arbitrationPolicy = roundRobinArbitrationPolicy,
    bool pruneIllegalTurns = false,
    super.name = 'ready_valid_mesh_router',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            _rvMeshDefPrefix(
              position,
              dimensionOrder,
              ingressDepth,
              egressDepth,
              arbitrationPolicy,
              pruneIllegalTurns,
            ),
            [
              for (final port in position.ports) ...[
                if (upstreams[port] case final upstream?) upstream.data,
                if (downstreams[port] case final downstream?) downstream.data,
              ],
            ],
          ),
        ) {
    position
      ..validatePorts(upstreams.keys, 'upstreams')
      ..validatePorts(downstreams.keys, 'downstreams');
    if (!rohdPayloadsCompatible([
      for (final port in [...upstreams.values, ...downstreams.values])
        port.data,
    ], ignoreConstantNames: true)) {
      throw ArgumentError('Mesh flit schemas must be compatible across ports.');
    }
    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);
    final ports = position.ports;
    for (final port in ports) {
      upstreams[port]!.requireProviderComposableWith(
          ReadyValidContract.validThenReady,
          consumerName: name);
      downstreams[port]!.requireConsumerComposableWith(
          ReadyValidContract.irrevocable,
          providerName: name);
    }
    this.upstreams = Map.unmodifiable({
      for (final port in ports)
        port: addPairInterface(upstreams[port]!, PairRole.consumer,
            uniquify: (signal) => 'input_${port.name}_$signal'),
    });
    this.downstreams = Map.unmodifiable({
      for (final port in ports)
        port: addPairInterfaceFrom(
          IrrevocableReadyValidInterface(downstreams[port]!.data.cloneTyped()),
          downstreams[port]!,
          PairRole.provider,
          uniquify: (signal) => 'output_${port.name}_$signal',
        ),
    });
    final ingress = {
      for (final port in ports)
        port: (
          admit: Logic(name: '${name}_${port.name}_admit'),
          flit: this.upstreams[port]!.data.cloneTyped(),
        ),
    };
    final take = {
      for (final port in ports) port: Logic(name: '${name}_${port.name}_take'),
    };
    final core = MeshRouter<Payload>(
      clk: clock,
      reset: rst,
      position: position,
      ingress: ingress,
      take: take,
      dimensionOrder: dimensionOrder,
      ingressDepth: ingressDepth,
      egressDepth: egressDepth,
      arbitrationPolicy: arbitrationPolicy,
      pruneIllegalTurns: pruneIllegalTurns,
      name: '${name}_core',
    );
    final status = <MeshPort, MeshRouterIngressStatus>{};
    final ingressPolicy = ReadyValidIngressAttachmentPolicy<MeshFlit<Payload>>(
      supportsSameCycleReplacement: true,
      storageDepth: ingressDepth,
      coreGatesAccept: true,
    );
    final egressPolicy = ReadyValidEgressAttachmentPolicy<MeshFlit<Payload>>(
      coreGatesTransfer: true,
    );
    for (final port in ports) {
      final upstream = this.upstreams[port]!;
      final input = core.ingressStatus[port]!;
      final output = core.offers[port]!;
      ingressPolicy.attach(
        upstream: upstream,
        canAccept: input.canAdmit,
        accept: ingress[port]!.admit,
        payload: ingress[port]!.flit,
      );
      egressPolicy.attach(
        downstream: this.downstreams[port]!,
        offerValid: output.valid,
        payload: output.flit,
        transfer: take[port]!,
      );
      status[port] = (
        canAdmit: upstream.ready,
        slotReleased: addOutput('slotReleased_${port.name}')
          ..gets(input.slotReleased),
        invalidDestination: addOutput('invalidDestination_${port.name}')
          ..gets(input.invalidDestination),
      );
    }
    ingressStatus = Map.unmodifiable(status);
  }
}
