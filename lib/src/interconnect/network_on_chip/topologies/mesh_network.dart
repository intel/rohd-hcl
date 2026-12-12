// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// mesh_network.dart
// Protocol-neutral 2-D mesh network generator and ready/valid shell.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A protocol-neutral `columns x rows` 2-D mesh network composed of
/// [MeshRouter] nodes.
///
/// Internal north/south/east/west neighbor links are wired automatically.
/// Callers drive only the local endpoint `ingress` and `take` actions, indexed
/// `[y][x]`.
/// {@category Interconnect}
class MeshNetwork<Payload extends Logic> extends Module {
  /// Number of columns (X extent).
  final int columns;

  /// Number of rows (Y extent).
  final int rows;

  /// Dimension traversal order used by all routers.
  final DimensionOrder dimensionOrder;

  /// Local ingress status per node, indexed `[y][x]`.
  late final List<List<MeshRouterIngressStatus>> ingressStatus;

  /// Local retained egress offers per node, indexed `[y][x]`.
  late final List<List<MeshRouterOffer<Payload>>> offers;

  /// Creates a `columns x rows` protocol-neutral mesh network.
  MeshNetwork({
    required Logic clk,
    required Logic reset,
    required this.columns,
    required this.rows,
    required List<List<MeshRouterIngress<Payload>>> ingress,
    required List<List<Logic>> take,
    this.dimensionOrder = DimensionOrder.xy,
    int ingressDepth = 1,
    int egressDepth = 1,
    ArbitrationPolicy arbitrationPolicy = roundRobinArbitrationPolicy,
    bool pruneIllegalTurns = false,
    super.name = 'mesh_network',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'MeshNetwork_${columns}x${rows}_${dimensionOrder.name}_'
            'D${ingressDepth}_${egressDepth}_'
            '${pruneIllegalTurns ? 'pruned_' : ''}',
            [
              for (final row in ingress)
                for (final endpoint in row) endpoint.flit,
            ],
          ),
        ) {
    if (columns < 1 || rows < 1) {
      throw ArgumentError('columns and rows must be positive.');
    }
    if (ingress.length != rows ||
        take.length != rows ||
        ingress.any((r) => r.length != columns) ||
        take.any((r) => r.length != columns)) {
      throw ArgumentError(
          'ingress and take must be $rows x $columns 2-D grids.');
    }
    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);
    final templateFlit = ingress[0][0].flit;

    final nodeIngress = List.generate(
      rows,
      (y) => List.generate(columns, (x) {
        final pos = MeshPosition(columns: columns, rows: rows, x: x, y: y);
        return <MeshPort, MeshRouterIngress<Payload>>{
          for (final port in pos.ports)
            if (port == MeshPort.local)
              MeshPort.local: (
                admit: addInput('admit_${x}_$y', ingress[y][x].admit),
                flit: addTypedInput('ingress_${x}_$y', ingress[y][x].flit),
              )
            else
              port: (
                admit: Logic(name: '${name}_n_${x}_${y}_${port.name}_admit'),
                flit: templateFlit.cloneTyped(
                    name: '${name}_n_${x}_${y}_${port.name}_flit'),
              ),
        };
      }),
    );
    final nodeTake = List.generate(
      rows,
      (y) => List.generate(columns, (x) {
        final pos = MeshPosition(columns: columns, rows: rows, x: x, y: y);
        return <MeshPort, Logic>{
          for (final port in pos.ports)
            if (port == MeshPort.local)
              MeshPort.local: addInput('take_${x}_$y', take[y][x])
            else
              port: Logic(name: '${name}_n_${x}_${y}_${port.name}_take'),
        };
      }),
    );

    final routers = List.generate(
      rows,
      (y) => List.generate(
        columns,
        (x) => MeshRouter<Payload>(
          clk: clock,
          reset: rst,
          position: MeshPosition(columns: columns, rows: rows, x: x, y: y),
          ingress: nodeIngress[y][x],
          take: nodeTake[y][x],
          dimensionOrder: dimensionOrder,
          ingressDepth: ingressDepth,
          egressDepth: egressDepth,
          arbitrationPolicy: arbitrationPolicy,
          pruneIllegalTurns: pruneIllegalTurns,
          name: '${name}_r_${x}_$y',
        ),
      ),
    );

    void connectLink(
      int sx,
      int sy,
      MeshPort sPort,
      int dx,
      int dy,
      MeshPort dPort,
    ) {
      final src = routers[sy][sx];
      final dst = routers[dy][dx];
      final dstIn = nodeIngress[dy][dx][dPort]!;
      dstIn.admit <= src.offers[sPort]!.valid;
      dstIn.flit <= src.offers[sPort]!.flit;
      nodeTake[sy][sx][sPort]! <= dst.ingressStatus[dPort]!.canAdmit;
    }

    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < columns; x++) {
        if (x + 1 < columns) {
          connectLink(x, y, MeshPort.east, x + 1, y, MeshPort.west);
          connectLink(x + 1, y, MeshPort.west, x, y, MeshPort.east);
        }
        if (y + 1 < rows) {
          connectLink(x, y, MeshPort.south, x, y + 1, MeshPort.north);
          connectLink(x, y + 1, MeshPort.north, x, y, MeshPort.south);
        }
      }
    }

    ingressStatus = List.unmodifiable([
      for (var y = 0; y < rows; y++)
        List<MeshRouterIngressStatus>.unmodifiable([
          for (var x = 0; x < columns; x++)
            (
              canAdmit: addOutput('canAdmit_${x}_$y')
                ..gets(routers[y][x].ingressStatus[MeshPort.local]!.canAdmit),
              slotReleased: addOutput('slotReleased_${x}_$y')
                ..gets(
                    routers[y][x].ingressStatus[MeshPort.local]!.slotReleased),
              invalidDestination: addOutput('invalidDestination_${x}_$y')
                ..gets(routers[y][x]
                    .ingressStatus[MeshPort.local]!
                    .invalidDestination),
            ),
        ]),
    ]);

    offers = List.unmodifiable([
      for (var y = 0; y < rows; y++)
        List<MeshRouterOffer<Payload>>.unmodifiable([
          for (var x = 0; x < columns; x++)
            (
              valid: addOutput('offerValid_${x}_$y')
                ..gets(routers[y][x].offers[MeshPort.local]!.valid),
              flit: addTypedPayloadOutput(
                this,
                'egress_${x}_$y',
                routers[y][x].offers[MeshPort.local]!.flit,
              )..gets(routers[y][x].offers[MeshPort.local]!.flit),
            ),
        ]),
    ]);
  }
}

/// A ready/valid shell around [MeshNetwork] with independent local attachments.
/// {@category Interconnect}
class ReadyValidMeshNetwork<Payload extends Logic> extends Module {
  /// Number of columns (X extent).
  final int columns;

  /// Number of rows (Y extent).
  final int rows;

  /// Local ready/valid ingress ports, indexed `[y][x]`.
  late final List<List<ReadyValidInterface<MeshFlit<Payload>>>> upstreams;

  /// Local irrevocable ready/valid egress ports, indexed `[y][x]`.
  late final List<List<IrrevocableReadyValidInterface<MeshFlit<Payload>>>>
      downstreams;

  /// Local ingress status per node, indexed `[y][x]`.
  late final List<List<MeshRouterIngressStatus>> ingressStatus;

  /// Creates a ready/valid `columns x rows` 2-D mesh network.
  ReadyValidMeshNetwork({
    required Logic clk,
    required Logic reset,
    required this.columns,
    required this.rows,
    required List<List<ReadyValidInterface<MeshFlit<Payload>>>> upstreams,
    required List<List<ReadyValidInterface<MeshFlit<Payload>>>> downstreams,
    DimensionOrder dimensionOrder = DimensionOrder.xy,
    int ingressDepth = 1,
    int egressDepth = 1,
    ArbitrationPolicy arbitrationPolicy = roundRobinArbitrationPolicy,
    bool pruneIllegalTurns = false,
    super.name = 'ready_valid_mesh_network',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'ReadyValidMeshNetwork_${columns}x${rows}_${dimensionOrder.name}_'
            'D${ingressDepth}_${egressDepth}_'
            '${pruneIllegalTurns ? 'pruned_' : ''}',
            [
              for (final row in upstreams)
                for (final port in row) port.data,
            ],
          ),
        ) {
    if (upstreams.length != rows ||
        downstreams.length != rows ||
        upstreams.any((r) => r.length != columns) ||
        downstreams.any((r) => r.length != columns)) {
      throw ArgumentError(
          'upstreams and downstreams must be $rows x $columns 2-D grids.');
    }
    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);

    this.upstreams = List.unmodifiable([
      for (var y = 0; y < rows; y++)
        List<ReadyValidInterface<MeshFlit<Payload>>>.unmodifiable([
          for (var x = 0; x < columns; x++)
            addPairInterface(
              upstreams[y][x],
              PairRole.consumer,
              uniquify: (sig) => 'in_${x}_${y}_$sig',
            ),
        ]),
    ]);
    this.downstreams = List.unmodifiable([
      for (var y = 0; y < rows; y++)
        List<IrrevocableReadyValidInterface<MeshFlit<Payload>>>.unmodifiable([
          for (var x = 0; x < columns; x++)
            addPairInterfaceFrom(
              IrrevocableReadyValidInterface(
                  downstreams[y][x].data.cloneTyped()),
              downstreams[y][x],
              PairRole.provider,
              uniquify: (sig) => 'out_${x}_${y}_$sig',
            ),
        ]),
    ]);

    final ingress = [
      for (var y = 0; y < rows; y++)
        [
          for (var x = 0; x < columns; x++)
            (
              admit: Logic(name: '${name}_${x}_${y}_admit'),
              flit: this.upstreams[y][x].data.cloneTyped(),
            ),
        ],
    ];
    final take = [
      for (var y = 0; y < rows; y++)
        [
          for (var x = 0; x < columns; x++)
            Logic(name: '${name}_${x}_${y}_take'),
        ],
    ];

    final core = MeshNetwork<Payload>(
      clk: clock,
      reset: rst,
      columns: columns,
      rows: rows,
      ingress: ingress,
      take: take,
      dimensionOrder: dimensionOrder,
      ingressDepth: ingressDepth,
      egressDepth: egressDepth,
      arbitrationPolicy: arbitrationPolicy,
      pruneIllegalTurns: pruneIllegalTurns,
      name: '${name}_core',
    );

    final ingressPolicy = ReadyValidIngressAttachmentPolicy<MeshFlit<Payload>>(
      supportsSameCycleReplacement: true,
      storageDepth: ingressDepth,
      coreGatesAccept: true,
    );
    final egressPolicy = ReadyValidEgressAttachmentPolicy<MeshFlit<Payload>>(
      coreGatesTransfer: true,
    );

    ingressStatus = List.unmodifiable([
      for (var y = 0; y < rows; y++)
        List<MeshRouterIngressStatus>.unmodifiable([
          for (var x = 0; x < columns; x++)
            () {
              final up = this.upstreams[y][x];
              final st = core.ingressStatus[y][x];
              final out = core.offers[y][x];
              ingressPolicy.attach(
                upstream: up,
                canAccept: st.canAdmit,
                accept: ingress[y][x].admit,
                payload: ingress[y][x].flit,
              );
              egressPolicy.attach(
                downstream: this.downstreams[y][x],
                offerValid: out.valid,
                payload: out.flit,
                transfer: take[y][x],
              );
              return (
                canAdmit: up.ready,
                slotReleased: addOutput('slotReleased_${x}_$y')
                  ..gets(st.slotReleased),
                invalidDestination: addOutput('invalidDestination_${x}_$y')
                  ..gets(st.invalidDestination),
              );
            }(),
        ]),
    ]);
  }
}
