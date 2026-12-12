// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi_stream_network_interface.dart
// AXI4-Stream Network Interface (chimney) bridges to/from MeshFlit streams
// using TableRouteComputer for TDEST-to-coordinate lookup.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Typed payload carrying an AXI4-Stream beat across a NoC flit.
/// {@category Interconnect}
class AxiStreamFlitPayload extends LogicStructure
    implements PayloadShapeMetadata {
  /// Width of `TDATA`.
  final int dataWidth;

  /// Width of `TID` (zero when omitted).
  final int idWidth;

  /// Width of `TUSER` (zero when omitted).
  final int userWidth;

  /// Stream data (`TDATA`).
  Logic get data => elements[0];

  /// Byte strobes (`TSTRB`).
  Logic get strb => elements[1];

  /// Byte keeps (`TKEEP`).
  Logic get keep => elements[2];

  /// Packet boundary (`TLAST`).
  Logic get last => elements[3];

  /// Optional stream ID (`TID`).
  Logic? get id => idWidth > 0 ? elements[4] : null;

  /// Optional user sideband (`TUSER`).
  Logic? get user => userWidth > 0 ? elements[idWidth > 0 ? 5 : 4] : null;

  @override
  String get payloadShapeMetadata =>
      'rohd_hcl.axi_stream_flit_payload.$dataWidth.$idWidth.$userWidth';

  /// Creates an AXI4-Stream flit payload matching [dataWidth], [idWidth], and
  /// [userWidth].
  AxiStreamFlitPayload({
    required this.dataWidth,
    this.idWidth = 0,
    this.userWidth = 0,
    String name = 'axi_stream_flit_payload',
  }) : super([
          Logic(name: 'data', width: dataWidth),
          Logic(name: 'strb', width: dataWidth ~/ 8),
          Logic(name: 'keep', width: dataWidth ~/ 8),
          Logic(name: 'last'),
          if (idWidth > 0) Logic(name: 'id', width: idWidth),
          if (userWidth > 0) Logic(name: 'user', width: userWidth),
        ], name: name);

  AxiStreamFlitPayload._clone(AxiStreamFlitPayload source, {String? name})
      : dataWidth = source.dataWidth,
        idWidth = source.idWidth,
        userWidth = source.userWidth,
        super(source.elements.map((e) => e.cloneTyped()).toList(),
            name: name ?? source.name);

  @override
  AxiStreamFlitPayload clone({String? name}) =>
      AxiStreamFlitPayload._clone(this, name: name);
}

/// Bridges an [Axi4StreamInterface] source onto a mesh network's local
/// [ReadyValidInterface] of `MeshFlit<AxiStreamFlitPayload>`.
///
/// Maps `TDEST` to a `(x, y)` [MeshCoordinate] using [TableRouteComputer]
/// where each [RouteTableEntry.outputPort] encodes `y * columns + x`.
/// Unmapped `TDEST` beats are backpressured and reported on [unmappedDest].
/// {@category Interconnect}
class AxiStreamMeshIngressBridge extends Module {
  /// Upstream AXI4-Stream consumer port.
  late final Axi4StreamInterface upstream;

  /// Downstream mesh flit provider port.
  late final ReadyValidInterface<MeshFlit<AxiStreamFlitPayload>> downstream;

  /// High when an offered AXI-Stream beat has an unmapped `TDEST`.
  Logic get unmappedDest => output('unmappedDest');

  /// Creates an AXI4-Stream to mesh-flit ingress bridge (TX chimney).
  AxiStreamMeshIngressBridge({
    required Axi4StreamInterface upstream,
    required ReadyValidInterface<MeshFlit<AxiStreamFlitPayload>> downstream,
    required List<RouteTableEntry> destinationTable,
    super.name = 'axi_stream_mesh_ingress_bridge',
  }) : super(
          definitionName: 'AxiStreamMeshIngressBridge_'
              'W${upstream.dataWidth}_'
              '${downstream.data.destination.columns}x'
              '${downstream.data.destination.rows}',
        ) {
    if (upstream.dest == null) {
      throw ArgumentError(
        'upstream Axi4StreamInterface must have destWidth > 0.',
      );
    }
    this.upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (s) => 's_axis_$s',
    );
    this.downstream = addPairInterface(
      downstream,
      PairRole.provider,
      uniquify: (s) => 'm_mesh_$s',
    );
    addOutput('unmappedDest');

    final cols = this.downstream.data.destination.columns;
    final rows = this.downstream.data.destination.rows;
    final table = TableRouteComputer(
      address: this.upstream.dest!,
      outputCount: cols * rows,
      entries: destinationTable,
      name: '${name}_sam',
    );

    final validDest = ~table.noMatch;
    unmappedDest <= this.upstream.valid & table.noMatch;
    this.downstream.valid <= this.upstream.valid & validDest;
    this.upstream.ready <= this.downstream.ready & validDest;

    // Decode flat node index `y * cols + x` into (x, y) coordinates.
    final dstX = this.downstream.data.destination.x;
    final dstY = this.downstream.data.destination.y;
    Logic xVal = Const(0, width: dstX.width);
    Logic yVal = Const(0, width: dstY.width);
    for (var y = rows - 1; y >= 0; y--) {
      for (var x = cols - 1; x >= 0; x--) {
        final nodeId = y * cols + x;
        final isNode = table.outputPort.eq(nodeId);
        xVal = mux(isNode, Const(x, width: dstX.width), xVal);
        yVal = mux(isNode, Const(y, width: dstY.width), yVal);
      }
    }
    dstX <= xVal;
    dstY <= yVal;

    final payload = this.downstream.data.data;
    payload.data <= this.upstream.data;
    payload.strb <= this.upstream.strb;
    payload.keep <= this.upstream.keep;
    payload.last <= this.upstream.last;
    if (payload.id != null && this.upstream.id != null) {
      payload.id! <= this.upstream.id!;
    }
    if (payload.user != null && this.upstream.user != null) {
      payload.user! <= this.upstream.user!;
    }
  }
}

/// Bridges a mesh network's local [ReadyValidInterface] of
/// `MeshFlit<AxiStreamFlitPayload>` onto an [Axi4StreamInterface] sink.
/// {@category Interconnect}
class AxiStreamMeshEgressBridge extends Module {
  /// Upstream mesh flit consumer port.
  late final ReadyValidInterface<MeshFlit<AxiStreamFlitPayload>> upstream;

  /// Downstream AXI4-Stream provider port.
  late final Axi4StreamInterface downstream;

  /// Creates a mesh-flit to AXI4-Stream egress bridge (RX chimney).
  AxiStreamMeshEgressBridge({
    required ReadyValidInterface<MeshFlit<AxiStreamFlitPayload>> upstream,
    required Axi4StreamInterface downstream,
    super.name = 'axi_stream_mesh_egress_bridge',
  }) : super(
          definitionName: 'AxiStreamMeshEgressBridge_'
              'W${downstream.dataWidth}_'
              '${upstream.data.destination.columns}x'
              '${upstream.data.destination.rows}',
        ) {
    this.upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (s) => 's_mesh_$s',
    );
    this.downstream = addPairInterface(
      downstream,
      PairRole.provider,
      uniquify: (s) => 'm_axis_$s',
    );

    this.downstream.valid <= this.upstream.valid;
    this.upstream.ready <= this.downstream.ready;

    final payload = this.upstream.data.data;
    this.downstream.data <= payload.data;
    this.downstream.strb <= payload.strb;
    this.downstream.keep <= payload.keep;
    this.downstream.last <= payload.last;
    if (this.downstream.id != null && payload.id != null) {
      this.downstream.id! <= payload.id!;
    }
    if (this.downstream.user != null && payload.user != null) {
      this.downstream.user! <= payload.user!;
    }
    if (this.downstream.dest != null) {
      final cols = this.upstream.data.destination.columns;
      final destW = this.downstream.dest!.width;
      final xExt = this.upstream.data.destination.x.zeroExtend(destW);
      final yExt = this.upstream.data.destination.y.zeroExtend(destW);
      this.downstream.dest! <= yExt * Const(cols, width: destW) + xExt;
    }
  }
}
