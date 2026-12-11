// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// config_noc.dart
// Configurators for Network-on-Chip routing, routers, topologies,
// packetization, flit width conversion, and AXI4-Stream bridges.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Boundary selection for protocol-neutral NoC cores vs ready/valid shells.
enum NocConfiguratorBoundary {
  /// Protocol-neutral action core.
  actions,

  /// Ready/valid shell.
  readyValid,
}

/// Direction selection for paired TX/RX or serialize/deserialize NoC blocks.
enum NocConfiguratorDirection {
  /// Forward / ingress / packetize / downsize direction.
  forward,

  /// Reverse / egress / depacketize / upsize direction.
  reverse,
}

/// Mode selection for [MeshRouteComputerConfigurator].
enum MeshRouteComputerMode {
  /// Deterministic XY or YX dimension-ordered route computer.
  dimensionOrdered,

  /// Multi-candidate turn-model / adaptive route computer.
  candidateMask,

  /// Two-hop lookahead dimension-ordered route computer.
  lookahead,
}

/// Configurator for 2-D mesh route computers.
class MeshRouteComputerConfigurator extends Configurator
    implements ConfiguratorDocumentation {
  @override
  ComponentCategory get category => ComponentCategory.interconnect;

  @override
  String get subcategory => 'routing';

  @override
  String get documentationPath =>
      'components/interconnect.md#route-computers';

  /// Selected route-computer variant.
  final ChoiceConfigKnob<MeshRouteComputerMode> modeKnob = ChoiceConfigKnob(
    MeshRouteComputerMode.values,
    value: MeshRouteComputerMode.candidateMask,
    choiceLabels: const {
      MeshRouteComputerMode.dimensionOrdered: 'Dimension-Ordered (DOR)',
      MeshRouteComputerMode.candidateMask: 'Turn-Model / Adaptive Mask',
      MeshRouteComputerMode.lookahead: 'Lookahead (Next-Hop)',
    },
  );

  /// Dimension order for DOR and lookahead modes.
  final ChoiceConfigKnob<DimensionOrder> orderKnob = ChoiceConfigKnob(
    DimensionOrder.values,
    value: DimensionOrder.xy,
  );

  /// Routing algorithm for candidate-mask mode.
  final ChoiceConfigKnob<MeshRoutingAlgorithm> algorithmKnob = ChoiceConfigKnob(
    MeshRoutingAlgorithm.values,
    value: MeshRoutingAlgorithm.oddEven,
  );

  /// Mesh columns.
  final IntConfigKnob columnsKnob = PositiveIntConfigKnob(value: 4);

  /// Mesh rows.
  final IntConfigKnob rowsKnob = PositiveIntConfigKnob(value: 4);

  @override
  Module createModule() {
    final cur = MeshCoordinate(
      columns: columnsKnob.value,
      rows: rowsKnob.value,
      name: 'current',
    );
    final dst = MeshCoordinate(
      columns: columnsKnob.value,
      rows: rowsKnob.value,
      name: 'destination',
    );
    return switch (modeKnob.value) {
      MeshRouteComputerMode.dimensionOrdered => DimensionOrderedRouteComputer(
          current: cur,
          destination: dst,
          order: orderKnob.value,
        ),
      MeshRouteComputerMode.candidateMask => MeshRouteCandidateComputer(
          current: cur,
          destination: dst,
          algorithm: algorithmKnob.value,
        ),
      MeshRouteComputerMode.lookahead => LookaheadRouteComputer(
          current: cur,
          destination: dst,
          order: orderKnob.value,
        ),
    };
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Mode': modeKnob,
        if (modeKnob.value == MeshRouteComputerMode.candidateMask)
          'Algorithm': algorithmKnob
        else
          'Dimension Order': orderKnob,
        'Columns': columnsKnob,
        'Rows': rowsKnob,
      };

  @override
  String get name => 'Mesh Route Computer';
}

/// Configurator for [RingRouteComputer].
class RingRouteComputerConfigurator extends Configurator
    implements ConfiguratorDocumentation {
  @override
  ComponentCategory get category => ComponentCategory.interconnect;

  @override
  String get subcategory => 'routing';

  @override
  String get documentationPath =>
      'components/interconnect.md#route-computers';

  /// Number of nodes on the ring.
  final IntConfigKnob nodeCountKnob = IntConfigKnob(value: 4, minValue: 2);

  /// Whether bidirectional shortest-path routing is enabled.
  final ToggleConfigKnob bidirectionalKnob = ToggleConfigKnob(value: true);

  @override
  Module createModule() => RingRouteComputer(
        current: RingCoordinate(nodeCount: nodeCountKnob.value, name: 'cur'),
        destination:
            RingCoordinate(nodeCount: nodeCountKnob.value, name: 'dst'),
        bidirectional: bidirectionalKnob.value,
      );

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Node Count': nodeCountKnob,
        'Bidirectional': bidirectionalKnob,
      };

  @override
  String get name => 'Ring Route Computer';
}

/// Configurator for [TableRouteComputer].
class TableRouteComputerConfigurator extends Configurator
    implements ConfiguratorDocumentation {
  @override
  ComponentCategory get category => ComponentCategory.interconnect;

  @override
  String get subcategory => 'routing';

  @override
  String get documentationPath =>
      'components/interconnect.md#route-computers';

  /// Width of the lookup address.
  final IntConfigKnob addressWidthKnob = IntConfigKnob(value: 8, minValue: 2);

  /// Number of output ports.
  final IntConfigKnob outputCountKnob = IntConfigKnob(value: 4, minValue: 2);

  @override
  Module createModule() {
    final width = addressWidthKnob.value;
    final outputs = outputCountKnob.value;
    final space = BigInt.one << width;
    final step = space ~/ BigInt.from(outputs);
    final entries = <RouteTableEntry>[];
    for (var i = 0; i < outputs; i++) {
      final start = step * BigInt.from(i);
      final end =
          i == outputs - 1 ? space - BigInt.one : start + step - BigInt.one;
      if (start <= end) {
        entries.add(RouteTableEntry(start: start, end: end, outputPort: i));
      }
    }
    return TableRouteComputer(
      address: Logic(name: 'address', width: width),
      outputCount: outputs,
      entries: entries,
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Address Width': addressWidthKnob,
        'Output Count': outputCountKnob,
      };

  @override
  String get name => 'Table Route Computer';
}

/// Configurator for [MeshRouter] and [ReadyValidMeshRouter].
class MeshRouterConfigurator extends Configurator
    implements ConfiguratorDocumentation {
  @override
  ComponentCategory get category => ComponentCategory.interconnect;

  @override
  String get subcategory => 'routers';

  @override
  String get documentationPath =>
      'components/interconnect.md#routers-and-topologies';

  /// Action core vs ready/valid shell.
  final ChoiceConfigKnob<NocConfiguratorBoundary> boundaryKnob =
      ChoiceConfigKnob(
    NocConfiguratorBoundary.values,
    value: NocConfiguratorBoundary.readyValid,
  );

  /// Dimension order.
  final ChoiceConfigKnob<DimensionOrder> orderKnob = ChoiceConfigKnob(
    DimensionOrder.values,
    value: DimensionOrder.xy,
  );

  /// Payload width.
  final IntConfigKnob dataWidthKnob = PositiveIntConfigKnob(value: 8);

  /// Ingress queue depth.
  final IntConfigKnob ingressDepthKnob = PositiveIntConfigKnob(value: 1);

  /// Egress queue depth.
  final IntConfigKnob egressDepthKnob = PositiveIntConfigKnob(value: 1);

  /// Whether to prune illegal DOR turns from egress muxes.
  final ToggleConfigKnob pruneTurnsKnob = ToggleConfigKnob(value: true);

  @override
  Module createModule() {
    final clk = Logic(name: 'clk');
    final reset = Logic(name: 'reset');
    final pos = MeshPosition(columns: 3, rows: 3, x: 1, y: 1);
    MeshFlit<Logic> makeFlit() => MeshFlit(
          Logic(name: 'data', width: dataWidthKnob.value),
          destination: MeshCoordinate(columns: 3, rows: 3),
        );
    if (boundaryKnob.value == NocConfiguratorBoundary.actions) {
      return MeshRouter<Logic>(
        clk: clk,
        reset: reset,
        position: pos,
        ingress: {
          for (final p in pos.ports)
            p: (admit: Logic(name: 'admit_${p.name}'), flit: makeFlit()),
        },
        take: {for (final p in pos.ports) p: Logic(name: 'take_${p.name}')},
        dimensionOrder: orderKnob.value,
        ingressDepth: ingressDepthKnob.value,
        egressDepth: egressDepthKnob.value,
        pruneIllegalTurns: pruneTurnsKnob.value,
      );
    }
    return ReadyValidMeshRouter<Logic>(
      clk: clk,
      reset: reset,
      position: pos,
      upstreams: {
        for (final p in pos.ports)
          p: ReadyAndValidInterface<MeshFlit<Logic>>(makeFlit()),
      },
      downstreams: {
        for (final p in pos.ports)
          p: ReadyAndValidInterface<MeshFlit<Logic>>(makeFlit()),
      },
      dimensionOrder: orderKnob.value,
      ingressDepth: ingressDepthKnob.value,
      egressDepth: egressDepthKnob.value,
      pruneIllegalTurns: pruneTurnsKnob.value,
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Boundary': boundaryKnob,
        'Dimension Order': orderKnob,
        'Data Width': dataWidthKnob,
        'Ingress Depth': ingressDepthKnob,
        'Egress Depth': egressDepthKnob,
        'Prune Illegal Turns': pruneTurnsKnob,
      };

  @override
  String get name => 'Mesh Router';
}

/// Configurator for [VirtualChannelRouter] and
/// [ReadyValidVirtualChannelRouter].
class VirtualChannelRouterConfigurator extends Configurator
    implements ConfiguratorDocumentation {
  @override
  ComponentCategory get category => ComponentCategory.interconnect;

  @override
  String get subcategory => 'routers';

  @override
  String get documentationPath =>
      'components/interconnect.md#routers-and-topologies';

  /// Action core vs ready/valid shell.
  final ChoiceConfigKnob<NocConfiguratorBoundary> boundaryKnob =
      ChoiceConfigKnob(
    NocConfiguratorBoundary.values,
    value: NocConfiguratorBoundary.actions,
  );

  /// Input buffer organization.
  final ChoiceConfigKnob<VirtualChannelInputBufferOrganization> storageKnob =
      ChoiceConfigKnob(
    VirtualChannelInputBufferOrganization.values,
    value: VirtualChannelInputBufferOrganization.privateQueues,
  );

  /// Switch allocator algorithm.
  final ChoiceConfigKnob<VirtualChannelSwitchAllocator> allocatorKnob =
      ChoiceConfigKnob(
    VirtualChannelSwitchAllocator.values,
    value: VirtualChannelSwitchAllocator.separable,
  );

  /// Number of physical ports (square N x N).
  final IntConfigKnob portCountKnob = IntConfigKnob(value: 2, minValue: 2);

  /// Virtual channels per port.
  final IntConfigKnob vcCountKnob = PositiveIntConfigKnob(value: 2);

  /// Input VC depth / shared capacity.
  final IntConfigKnob depthKnob = PositiveIntConfigKnob(value: 2);

  /// Payload width.
  final IntConfigKnob dataWidthKnob = PositiveIntConfigKnob(value: 8);

  @override
  Module createModule() {
    final clk = Logic(name: 'clk');
    final reset = Logic(name: 'reset');
    final ports = portCountKnob.value;
    final vcs = vcCountKnob.value;
    final depth = depthKnob.value;
    final w = dataWidthKnob.value;
    final totalOutVcs = ports * vcs;
    final credits = List.filled(totalOutVcs, depth);
    final creditReturns = [
      for (var i = 0; i < totalOutVcs; i++) Logic(name: 'cr_$i', width: 2),
    ];
    final pipeline = allocatorKnob.value ==
            VirtualChannelSwitchAllocator.iterativeISlip
        ? const VirtualChannelRouterPipelineConfig(routeVcAllocation: true)
        : const VirtualChannelRouterPipelineConfig();

    Logic routeGen(Logic data) => Const(1, width: ports);
    Logic alwaysOne(Logic data) => Const(1);

    if (boundaryKnob.value == NocConfiguratorBoundary.actions) {
      return VirtualChannelRouter<Logic>(
        clk: clk,
        reset: reset,
        ingress: [
          for (var i = 0; i < ports; i++)
            (
              admit: Logic(name: 'admit_$i'),
              request: PoolRequest<Logic>(
                Logic(name: 'data', width: w),
                poolCount: vcs,
              ),
            ),
        ],
        take: [for (var i = 0; i < ports; i++) Logic(name: 'take_$i')],
        creditReturnCounts: creditReturns,
        inputVcCount: vcs,
        outputVcCount: vcs,
        inputVcDepth: depth,
        maximumOutputVcCredits: credits,
        initialOutputVcCredits: credits,
        routeCandidateGenerator: routeGen,
        isFirst: alwaysOne,
        isFinal: alwaysOne,
        inputBufferOrganization: storageKnob.value,
        switchAllocator: allocatorKnob.value,
        pipelineConfig: pipeline,
      );
    }

    final upstreams = [
      for (var i = 0; i < ports; i++)
        ReadyAndValidInterface<PoolRequest<Logic>>(
          PoolRequest<Logic>(Logic(name: 'data', width: w), poolCount: vcs),
        ),
    ];
    final downstreams = [
      for (var i = 0; i < ports; i++)
        ReadyAndValidInterface<PoolRequest<Logic>>(
          PoolRequest<Logic>(Logic(name: 'data', width: w), poolCount: vcs),
        ),
    ];
    if (storageKnob.value ==
        VirtualChannelInputBufferOrganization.sharedCachedHeads) {
      return ReadyValidVirtualChannelRouter<Logic>.sharedCachedHeads(
        clk: clk,
        reset: reset,
        upstreams: upstreams,
        downstreams: downstreams,
        creditReturnCounts: creditReturns,
        inputVcCount: vcs,
        outputVcCount: vcs,
        inputCapacity: depth,
        maximumOutputVcCredits: credits,
        initialOutputVcCredits: credits,
        routeCandidateGenerator: routeGen,
        isFirst: alwaysOne,
        isFinal: alwaysOne,
        switchAllocator: allocatorKnob.value,
        pipelineConfig: pipeline,
      );
    }
    return ReadyValidVirtualChannelRouter<Logic>(
      clk: clk,
      reset: reset,
      upstreams: upstreams,
      downstreams: downstreams,
      creditReturnCounts: creditReturns,
      inputVcCount: vcs,
      outputVcCount: vcs,
      inputVcDepth: depth,
      maximumOutputVcCredits: credits,
      initialOutputVcCredits: credits,
      routeCandidateGenerator: routeGen,
      isFirst: alwaysOne,
      isFinal: alwaysOne,
      switchAllocator: allocatorKnob.value,
      pipelineConfig: pipeline,
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Boundary': boundaryKnob,
        'Input Storage': storageKnob,
        'Switch Allocator': allocatorKnob,
        'Port Count': portCountKnob,
        'VC Count': vcCountKnob,
        'Input Depth': depthKnob,
        'Data Width': dataWidthKnob,
      };

  @override
  String get name => 'Virtual Channel Router';
}

/// Configurator for [MeshNetwork] and [ReadyValidMeshNetwork].
class MeshNetworkConfigurator extends Configurator
    implements ConfiguratorDocumentation {
  @override
  ComponentCategory get category => ComponentCategory.interconnect;

  @override
  String get subcategory => 'topologies';

  @override
  String get documentationPath =>
      'components/interconnect.md#routers-and-topologies';

  /// Action core vs ready/valid shell.
  final ChoiceConfigKnob<NocConfiguratorBoundary> boundaryKnob =
      ChoiceConfigKnob(
    NocConfiguratorBoundary.values,
    value: NocConfiguratorBoundary.readyValid,
  );

  /// Dimension order.
  final ChoiceConfigKnob<DimensionOrder> orderKnob = ChoiceConfigKnob(
    DimensionOrder.values,
    value: DimensionOrder.xy,
  );

  /// Mesh columns.
  final IntConfigKnob columnsKnob = IntConfigKnob(value: 2, minValue: 2);

  /// Mesh rows.
  final IntConfigKnob rowsKnob = IntConfigKnob(value: 2, minValue: 2);

  /// Payload width.
  final IntConfigKnob dataWidthKnob = PositiveIntConfigKnob(value: 8);

  /// Whether to prune illegal DOR turns.
  final ToggleConfigKnob pruneTurnsKnob = ToggleConfigKnob(value: true);

  @override
  Module createModule() {
    final clk = Logic(name: 'clk');
    final reset = Logic(name: 'reset');
    final cols = columnsKnob.value;
    final rows = rowsKnob.value;
    MeshFlit<Logic> makeFlit() => MeshFlit(
          Logic(name: 'data', width: dataWidthKnob.value),
          destination: MeshCoordinate(columns: cols, rows: rows),
        );
    if (boundaryKnob.value == NocConfiguratorBoundary.actions) {
      return MeshNetwork<Logic>(
        clk: clk,
        reset: reset,
        columns: cols,
        rows: rows,
        ingress: [
          for (var y = 0; y < rows; y++)
            [
              for (var x = 0; x < cols; x++)
                (admit: Logic(name: 'admit_${x}_$y'), flit: makeFlit()),
            ],
        ],
        take: [
          for (var y = 0; y < rows; y++)
            [for (var x = 0; x < cols; x++) Logic(name: 'take_${x}_$y')],
        ],
        dimensionOrder: orderKnob.value,
        pruneIllegalTurns: pruneTurnsKnob.value,
      );
    }
    return ReadyValidMeshNetwork<Logic>(
      clk: clk,
      reset: reset,
      columns: cols,
      rows: rows,
      upstreams: [
        for (var y = 0; y < rows; y++)
          [
            for (var x = 0; x < cols; x++)
              ReadyAndValidInterface<MeshFlit<Logic>>(makeFlit()),
          ],
      ],
      downstreams: [
        for (var y = 0; y < rows; y++)
          [
            for (var x = 0; x < cols; x++)
              ReadyAndValidInterface<MeshFlit<Logic>>(makeFlit()),
          ],
      ],
      dimensionOrder: orderKnob.value,
      pruneIllegalTurns: pruneTurnsKnob.value,
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Boundary': boundaryKnob,
        'Dimension Order': orderKnob,
        'Columns': columnsKnob,
        'Rows': rowsKnob,
        'Data Width': dataWidthKnob,
        'Prune Illegal Turns': pruneTurnsKnob,
      };

  @override
  String get name => 'Mesh Network';
}

/// Configurator for [RingNetwork] and [ReadyValidRingNetwork].
class RingNetworkConfigurator extends Configurator
    implements ConfiguratorDocumentation {
  @override
  ComponentCategory get category => ComponentCategory.interconnect;

  @override
  String get subcategory => 'topologies';

  @override
  String get documentationPath =>
      'components/interconnect.md#routers-and-topologies';

  /// Action core vs ready/valid shell.
  final ChoiceConfigKnob<NocConfiguratorBoundary> boundaryKnob =
      ChoiceConfigKnob(
    NocConfiguratorBoundary.values,
    value: NocConfiguratorBoundary.readyValid,
  );

  /// Number of ring nodes.
  final IntConfigKnob nodeCountKnob = IntConfigKnob(value: 4, minValue: 2);

  /// Payload width.
  final IntConfigKnob dataWidthKnob = PositiveIntConfigKnob(value: 8);

  /// Bidirectional ring links.
  final ToggleConfigKnob bidirectionalKnob = ToggleConfigKnob(value: true);

  /// Bubble flow control guard.
  final ToggleConfigKnob bubbleKnob = ToggleConfigKnob(value: true);

  @override
  Module createModule() {
    final clk = Logic(name: 'clk');
    final reset = Logic(name: 'reset');
    final n = nodeCountKnob.value;
    RingFlit<Logic> makeFlit() => RingFlit(
          Logic(name: 'data', width: dataWidthKnob.value),
          destination: RingCoordinate(nodeCount: n),
        );
    if (boundaryKnob.value == NocConfiguratorBoundary.actions) {
      return RingNetwork<Logic>(
        clk: clk,
        reset: reset,
        nodeCount: n,
        ingress: [
          for (var i = 0; i < n; i++)
            (admit: Logic(name: 'admit_$i'), flit: makeFlit()),
        ],
        take: [for (var i = 0; i < n; i++) Logic(name: 'take_$i')],
        bidirectional: bidirectionalKnob.value,
        bubbleFlowControl: bubbleKnob.value,
      );
    }
    return ReadyValidRingNetwork<Logic>(
      clk: clk,
      reset: reset,
      nodeCount: n,
      upstreams: [
        for (var i = 0; i < n; i++)
          ReadyAndValidInterface<RingFlit<Logic>>(makeFlit()),
      ],
      downstreams: [
        for (var i = 0; i < n; i++)
          ReadyAndValidInterface<RingFlit<Logic>>(makeFlit()),
      ],
      bidirectional: bidirectionalKnob.value,
      bubbleFlowControl: bubbleKnob.value,
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Boundary': boundaryKnob,
        'Node Count': nodeCountKnob,
        'Data Width': dataWidthKnob,
        'Bidirectional': bidirectionalKnob,
        'Bubble Flow Control': bubbleKnob,
      };

  @override
  String get name => 'Ring Network';
}

/// Configurator for [NocPacketizer], [ReadyValidNocPacketizer],
/// [NocDepacketizer], and [ReadyValidNocDepacketizer].
class NocPacketizerConfigurator extends Configurator
    implements ConfiguratorDocumentation {
  @override
  ComponentCategory get category => ComponentCategory.interconnect;

  @override
  String get subcategory => 'packetization';

  @override
  String get documentationPath =>
      'components/interconnect.md#packetization-width-conversion-and-axi4-stream-bridges';

  /// Packetize vs depacketize direction.
  final ChoiceConfigKnob<NocConfiguratorDirection> directionKnob =
      ChoiceConfigKnob(
    NocConfiguratorDirection.values,
    value: NocConfiguratorDirection.forward,
    choiceLabels: const {
      NocConfiguratorDirection.forward: 'Packetizer',
      NocConfiguratorDirection.reverse: 'Depacketizer',
    },
  );

  /// Action core vs ready/valid shell.
  final ChoiceConfigKnob<NocConfiguratorBoundary> boundaryKnob =
      ChoiceConfigKnob(
    NocConfiguratorBoundary.values,
    value: NocConfiguratorBoundary.readyValid,
  );

  /// Header width.
  final IntConfigKnob headerWidthKnob = PositiveIntConfigKnob(value: 8);

  /// Body flit width.
  final IntConfigKnob bodyWidthKnob = PositiveIntConfigKnob(value: 8);

  /// Flits per packet.
  final IntConfigKnob flitCountKnob = PositiveIntConfigKnob(value: 3);

  @override
  Module createModule() {
    final clk = Logic(name: 'clk');
    final reset = Logic(name: 'reset');
    final hw = headerWidthKnob.value;
    final bw = bodyWidthKnob.value;
    final count = flitCountKnob.value;
    NocPacket<Logic, Logic> makePacket() => NocPacket(
          header: Logic(name: 'header', width: hw),
          payload: TypedLogicArray<Logic, LogicValue>(
            [count],
            ({name}) => Logic(name: name ?? 'body', width: bw),
          ),
        );
    NocFlit<Logic, Logic> makeFlit() => NocFlit(
          header: Logic(name: 'header', width: hw),
          data: Logic(name: 'body', width: bw),
        );

    if (directionKnob.value == NocConfiguratorDirection.forward) {
      return boundaryKnob.value == NocConfiguratorBoundary.actions
          ? NocPacketizer(
              clk: clk,
              reset: reset,
              packet: makePacket(),
              load: Logic(name: 'load'),
              advance: Logic(name: 'advance'),
            )
          : ReadyValidNocPacketizer(
              clk: clk,
              reset: reset,
              upstream: ReadyAndValidInterface(makePacket()),
              downstream: ReadyAndValidInterface(makeFlit()),
            );
    }
    return boundaryKnob.value == NocConfiguratorBoundary.actions
        ? NocDepacketizer(
            clk: clk,
            reset: reset,
            flit: makeFlit(),
            flitCount: count,
            write: Logic(name: 'write'),
            release: Logic(name: 'releaseFrame'),
          )
        : ReadyValidNocDepacketizer(
            clk: clk,
            reset: reset,
            upstream: ReadyAndValidInterface(makeFlit()),
            downstream: ReadyAndValidInterface(makePacket()),
          );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Direction': directionKnob,
        'Boundary': boundaryKnob,
        'Header Width': headerWidthKnob,
        'Body Width': bodyWidthKnob,
        'Flit Count': flitCountKnob,
      };

  @override
  String get name => 'NoC Packetizer';
}

/// Configurator for [FlitWidthDownsizer], [ReadyValidFlitWidthDownsizer],
/// [FlitWidthUpsizer], and [ReadyValidFlitWidthUpsizer].
class FlitWidthConverterConfigurator extends Configurator
    implements ConfiguratorDocumentation {
  @override
  ComponentCategory get category => ComponentCategory.interconnect;

  @override
  String get subcategory => 'packetization';

  @override
  String get documentationPath =>
      'components/interconnect.md#packetization-width-conversion-and-axi4-stream-bridges';

  /// Downsize vs upsize direction.
  final ChoiceConfigKnob<NocConfiguratorDirection> directionKnob =
      ChoiceConfigKnob(
    NocConfiguratorDirection.values,
    value: NocConfiguratorDirection.forward,
    choiceLabels: const {
      NocConfiguratorDirection.forward: 'Downsizer (Wide -> Narrow)',
      NocConfiguratorDirection.reverse: 'Upsizer (Narrow -> Wide)',
    },
  );

  /// Action core vs ready/valid shell.
  final ChoiceConfigKnob<NocConfiguratorBoundary> boundaryKnob =
      ChoiceConfigKnob(
    NocConfiguratorBoundary.values,
    value: NocConfiguratorBoundary.readyValid,
  );

  /// Narrow lane width.
  final IntConfigKnob narrowWidthKnob = PositiveIntConfigKnob(value: 8);

  /// Width conversion ratio.
  final IntConfigKnob ratioKnob = IntConfigKnob(value: 2, minValue: 2);

  @override
  Module createModule() {
    final clk = Logic(name: 'clk');
    final reset = Logic(name: 'reset');
    final nw = narrowWidthKnob.value;
    final ratio = ratioKnob.value;
    Frame<TypedLogicArray<Logic, LogicValue>> makeWide() => Frame(
          TypedLogicArray<Logic, LogicValue>(
            [ratio],
            ({name}) => Logic(name: name ?? 'lane', width: nw),
          ),
        );
    Frame<Logic> makeNarrow() => Frame(Logic(name: 'lane', width: nw));

    if (directionKnob.value == NocConfiguratorDirection.forward) {
      return boundaryKnob.value == NocConfiguratorBoundary.actions
          ? FlitWidthDownsizer(
              clk: clk,
              reset: reset,
              wideBeat: makeWide(),
              load: Logic(name: 'load'),
              advance: Logic(name: 'advance'),
            )
          : ReadyValidFlitWidthDownsizer(
              clk: clk,
              reset: reset,
              upstream: ReadyAndValidInterface(makeWide()),
              downstream: ReadyAndValidInterface(makeNarrow()),
            );
    }
    return boundaryKnob.value == NocConfiguratorBoundary.actions
        ? FlitWidthUpsizer(
            clk: clk,
            reset: reset,
            narrowBeat: makeNarrow(),
            ratio: ratio,
            write: Logic(name: 'write'),
            release: Logic(name: 'releaseFrame'),
          )
        : ReadyValidFlitWidthUpsizer(
            clk: clk,
            reset: reset,
            upstream: ReadyAndValidInterface(makeNarrow()),
            downstream: ReadyAndValidInterface(makeWide()),
          );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Direction': directionKnob,
        'Boundary': boundaryKnob,
        'Narrow Width': narrowWidthKnob,
        'Ratio': ratioKnob,
      };

  @override
  String get name => 'Flit Width Converter';
}

/// Configurator for [AxiStreamMeshIngressBridge] and
/// [AxiStreamMeshEgressBridge].
class AxiStreamMeshBridgeConfigurator extends Configurator
    implements ConfiguratorDocumentation {
  @override
  ComponentCategory get category => ComponentCategory.interconnect;

  @override
  String get subcategory => 'network_interface';

  @override
  String get documentationPath =>
      'components/interconnect.md#packetization-width-conversion-and-axi4-stream-bridges';

  /// Ingress (TX chimney) vs egress (RX chimney).
  final ChoiceConfigKnob<NocConfiguratorDirection> directionKnob =
      ChoiceConfigKnob(
    NocConfiguratorDirection.values,
    value: NocConfiguratorDirection.forward,
    choiceLabels: const {
      NocConfiguratorDirection.forward: 'Ingress Bridge (AXI-S -> Mesh)',
      NocConfiguratorDirection.reverse: 'Egress Bridge (Mesh -> AXI-S)',
    },
  );

  /// AXI4-Stream data width.
  final ChoiceConfigKnob<int> dataWidthKnob = ChoiceConfigKnob(
    const [8, 16, 32, 64],
    value: 16,
  );

  /// Mesh columns.
  final IntConfigKnob columnsKnob = IntConfigKnob(value: 2, minValue: 2);

  /// Mesh rows.
  final IntConfigKnob rowsKnob = IntConfigKnob(value: 2, minValue: 2);

  @override
  Module createModule() {
    final cols = columnsKnob.value;
    final rows = rowsKnob.value;
    final dw = dataWidthKnob.value;
    final axis = Axi4StreamInterface(dataWidth: dw, destWidth: 4);
    final mesh = ReadyAndValidInterface(
      MeshFlit(
        AxiStreamFlitPayload(dataWidth: dw, idWidth: 4),
        destination: MeshCoordinate(columns: cols, rows: rows),
      ),
    );
    if (directionKnob.value == NocConfiguratorDirection.forward) {
      return AxiStreamMeshIngressBridge(
        upstream: axis,
        downstream: mesh,
        destinationTable: [
          for (var i = 0; i < cols * rows; i++)
            RouteTableEntry.range(start: i, end: i, outputPort: i),
        ],
      );
    }
    return AxiStreamMeshEgressBridge(
      upstream: mesh,
      downstream: axis,
    );
  }

  @override
  Map<String, ConfigKnob<dynamic>> get knobs => {
        'Direction': directionKnob,
        'Data Width': dataWidthKnob,
        'Columns': columnsKnob,
        'Rows': rowsKnob,
      };

  @override
  String get name => 'AXI4-Stream Mesh Bridge';
}
