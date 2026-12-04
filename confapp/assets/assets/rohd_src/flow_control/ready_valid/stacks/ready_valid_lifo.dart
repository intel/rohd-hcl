// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_lifo.dart
// Ready/valid wrappers for register-backed and memory-backed LIFO storage.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Adapts a register-backed [Lifo] to ready/valid transport.
/// {@category Memory}
class ReadyValidLifo<LogicType extends Logic> extends Module
    implements ReadyValidStorageStatus {
  /// Maximum number of retained entries.
  final int depth;

  @override
  int get capacity => depth;

  /// Upstream interface that pushes entries.
  late final ReadyValidInterface<LogicType> upstream;

  /// Downstream interface that pops entries.
  late final IrrevocableReadyValidInterface<LogicType> downstream;

  /// Number of retained entries.
  @override
  Logic get occupancy => output('occupancy');

  /// High when no entry is retained.
  @override
  Logic get empty => output('empty');

  /// High when every entry is retained.
  @override
  Logic get full => output('full');

  /// High for invalid or conflicting storage requests.
  Logic get operationError => output('operationError');

  /// Creates a ready/valid LIFO.
  ReadyValidLifo(
      {required Logic clk,
      required Logic reset,
      required ReadyValidInterface<LogicType> upstream,
      required ReadyValidInterface<LogicType> downstream,
      required this.depth,
      String name = 'ready_valid_lifo'})
      : super(
            definitionName: 'ReadyValidLifo_D${depth}_'
                '${payloadShapesIdentity([upstream.data, downstream.data])}',
            name: name) {
    downstream.validatePayloadCompatibility(upstream.data);
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<LogicType>(downstream.data.cloneTyped()),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final lifo = Lifo<LogicType>(localClk, localReset,
        pushEnable: this.upstream.valid,
        pushData: this.upstream.data,
        popEnable: this.downstream.ready,
        replaceTopEnable: Const(0),
        replaceTopData: this.upstream.data,
        depth: depth,
        name: '${name}_storage');
    addOutput('occupancy', width: lifo.occupancy.width) <= lifo.occupancy;
    addOutput('empty') <= lifo.empty;
    addOutput('full') <= lifo.full;
    addOutput('operationError') <= lifo.operationError;
    this.upstream.ready <= ~lifo.full | this.downstream.ready;
    this.downstream.valid <= ~lifo.empty;
    this.downstream.data <= lifo.topData;
  }
}

/// A ready/valid LIFO with a registered top cache and synchronous backing
/// memory.
///
/// The externally offered top remains irrevocable. Deeper entries reside in
/// `memoryBuilder`-selected storage; after a pop the next top is refilled
/// before it is offered. This is intentionally distinct from `Lifo`, whose
/// direct `topData` and replacement API are combinational.
/// {@category Memory}
class ReadyValidRamLifo<LogicType extends Logic> extends Module
    implements ReadyValidStorageStatus {
  /// Maximum number of retained entries.
  final int depth;

  @override
  int get capacity => depth;

  /// Binding for entries below the registered top cache.
  late final SynchronousMemoryFunctor memoryFunctor;

  /// Required memory collision behavior.
  final SynchronousRamReadUnderWrite readUnderWrite;

  /// Fixed request-to-response latency of the backing memory.
  final int memoryReadLatency;

  /// Resolved backing-memory implementation and effective timing.
  late final SynchronousMemoryBinding memoryBinding;

  /// Upstream push interface.
  late final ReadyValidInterface<LogicType> upstream;

  /// Downstream pop interface.
  late final IrrevocableReadyValidInterface<LogicType> downstream;

  /// Optional ready/valid command that replaces the cached top entry.
  ///
  /// A concurrent push has priority and backpressures this command.
  late final ReadyValidInterface<LogicType>? replaceTop;

  /// High when [peekData] contains the current cached top entry.
  Logic get peekValid => output('peekValid');

  /// Current cached top entry, meaningful while [peekValid] is high.
  late final LogicType peekData;

  /// Number of retained entries, including the top cache.
  @override
  Logic get occupancy => output('occupancy');

  /// High when no entry is retained.
  @override
  Logic get empty => output('empty');

  /// High when every stack entry is retained.
  @override
  Logic get full => output('full');

  /// Creates a synchronous-memory-backed ready/valid LIFO.
  ReadyValidRamLifo({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<LogicType> upstream,
    required ReadyValidInterface<LogicType> downstream,
    required this.depth,
    SynchronousMemoryFunctor? memoryFunctor,
    MemoryConfiguration? memoryConfiguration,
    ReadyValidInterface<LogicType>? replaceTop,
    this.readUnderWrite = SynchronousRamReadUnderWrite.readFirst,
    this.memoryReadLatency = 1,
    String name = 'ready_valid_ram_lifo',
  }) : super(
          definitionName: 'ReadyValidRamLifo_D${depth}_'
              'L${memoryReadLatency}_U${readUnderWrite.name}_'
              'S${(memoryFunctor ?? RamLifo.selectMemoryFunctor(
                    memoryConfiguration,
                    dataWidth: upstream.data.width,
                    depth: depth,
                    memoryReadLatency: memoryReadLatency,
                    readUnderWrite: readUnderWrite,
                  )).identity}_'
              '${payloadShapesIdentity([
                upstream.data,
                downstream.data,
                if (replaceTop != null) replaceTop.data,
              ])}_R${replaceTop == null ? 0 : 1}',
          name: name,
        ) {
    if (!rohdPayloadsCompatible([
      upstream.data,
      downstream.data,
      if (replaceTop != null) replaceTop.data,
    ], ignoreConstantNames: true)) {
      throw ArgumentError('Push, output, and replacement payloads must be '
          'compatible.');
    }
    upstream.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    downstream.requireConsumerComposableWith(ReadyValidContract.irrevocable,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<LogicType>(
        downstream.data.cloneTyped(),
      ),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    if (replaceTop != null) {
      replaceTop.requireProviderComposableWith(ReadyValidContract.readyAndValid,
          consumerName: name);
      this.replaceTop = addPairInterface(replaceTop, PairRole.consumer,
          uniquify: (original) => 'replace_top_$original');
    } else {
      this.replaceTop = null;
    }

    final push = Logic(name: '${name}_push');
    final pop = Logic(name: '${name}_pop');
    final pushData = this.upstream.data.cloneTyped(name: '${name}_push_data');
    final replaceTopInterface = this.replaceTop;
    final replace =
        replaceTopInterface == null ? null : Logic(name: '${name}_replace_top');
    final replaceData =
        replaceTopInterface?.data.cloneTyped(name: '${name}_replace_top_data');
    final core = RamLifo<LogicType>(
      clk: localClk,
      reset: localReset,
      push: push,
      pushData: pushData,
      pop: pop,
      replaceTop: replace,
      replaceTopData: replaceData,
      depth: depth,
      memoryFunctor: memoryFunctor,
      memoryConfiguration: memoryConfiguration,
      readUnderWrite: readUnderWrite,
      memoryReadLatency: memoryReadLatency,
      name: '${name}_core',
    );
    this.memoryFunctor = core.memoryFunctor;
    memoryBinding = core.memoryBinding;

    ReadyValidIngressAttachmentPolicy<LogicType>(
      supportsSameCycleReplacement: true,
      storageDepth: depth,
    ).attach(
      upstream: this.upstream,
      canAccept: core.canPush,
      accept: push,
      payload: pushData,
    );
    ReadyValidEgressAttachmentPolicy<LogicType>().attach(
      downstream: this.downstream,
      offerValid: core.topValid,
      payload: core.topData,
      transfer: pop,
    );
    if (replaceTopInterface != null) {
      // Replacement yields to an offered push, even one stalled at capacity,
      // and to a ready downstream.
      ReadyValidIngressAttachmentPolicy<LogicType>(
        supportsSameCycleReplacement: false,
      ).attach(
        upstream: replaceTopInterface,
        canAccept:
            core.canReplaceTop! & ~this.downstream.ready & ~this.upstream.valid,
        accept: replace!,
        payload: replaceData!,
      );
    }

    addOutput('occupancy', width: core.occupancy.width) <= core.occupancy;
    addOutput('empty') <= core.empty;
    addOutput('full') <= core.full;
    addOutput('peekValid') <= core.topValid;
    peekData = addTypedPayloadOutput(this, 'peekData', upstream.data);
    peekData <= core.topData;
  }
}
