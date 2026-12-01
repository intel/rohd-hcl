// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_lifo.dart
// Ready/valid wrappers for register-backed and memory-backed LIFO storage.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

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

SynchronousMemoryFunctor _selectReadyValidRamLifoMemoryFunctor(
  MemoryConfiguration? configuration, {
  required int dataWidth,
  required int depth,
  required int memoryReadLatency,
  required SynchronousRamReadUnderWrite readUnderWrite,
}) {
  final request = SynchronousMemoryRequest(
    dataWidth: dataWidth,
    addrWidth: max(1, depth.log2Ceil),
    depth: depth,
    writePortCount: 1,
    readPortCount: 1,
    maskedWritePorts: const [false],
    readLatency: memoryReadLatency,
    readUnderWrite: readUnderWrite,
  );
  return resolveMemoryConfiguration(configuration).selectFunctor(request);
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
              'S${(memoryFunctor ?? _selectReadyValidRamLifoMemoryFunctor(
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
    this.memoryFunctor = memoryFunctor ??
        _selectReadyValidRamLifoMemoryFunctor(
          memoryConfiguration,
          dataWidth: upstream.data.width,
          depth: depth,
          memoryReadLatency: memoryReadLatency,
          readUnderWrite: readUnderWrite,
        );
    if (depth < 1 || memoryReadLatency < 1) {
      throw ArgumentError('depth and memoryReadLatency must be positive.');
    }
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

    final addressWidth = max(1, depth.log2Ceil);
    final countWidth = max(1, (depth + 1).log2Ceil);
    final topData = upstream.data.cloneTyped(name: '${name}_top_data');
    final topValid = Logic(name: '${name}_top_valid');
    addOutput('occupancy', width: countWidth);
    addOutput('empty');
    addOutput('full');
    empty <= occupancy.eq(0);
    full <= occupancy.eq(depth);
    this.downstream.valid <= topValid;
    this.downstream.data <= topData;
    addOutput('peekValid') <= topValid;
    peekData = addTypedPayloadOutput(this, 'peekData', upstream.data);
    peekData <= topData;

    final write = DataPortInterface(upstream.data.width, addressWidth);
    final read = SynchronousReadDataPortInterface(
      upstream.data.width,
      addressWidth,
    );
    final refill = ReadyAndValidInterface<Logic>(
      Logic(width: upstream.data.width, name: '${name}_refill'),
    );
    ReadResponseBuffer<Logic>(
      clk: localClk,
      reset: localReset,
      responseValid: read.valid,
      responseData: read.data,
      downstream: refill,
      name: '${name}_refill_buffer',
    );
    final refillData = upstream.data.cloneTyped(name: '${name}_refill_data')
      ..gets(refill.data);
    refill.ready <= ~topValid;

    final pushAccepted = this.upstream.accepted;
    final popAccepted = this.downstream.accepted;
    final moreThanOneEntry = occupancy
        .gt(Const(1, width: countWidth))
        .named('${name}_more_than_one_entry');
    final needsRefill = (popAccepted & ~pushAccepted & moreThanOneEntry)
        .named('${name}_needs_refill');
    final readLimiter = OutstandingRequestLimiter(
      clk: localClk,
      reset: localReset,
      requestRequested: needsRefill,
      responseValid: read.valid,
      maximumOutstanding: 1,
      name: '${name}_read_limiter',
    );
    final readIssue = readLimiter.requestIssued;
    final replaceAccepted = this.replaceTop?.accepted ?? Const(0);
    this.upstream.ready <=
        readLimiter.requestReady & (occupancy.lt(depth) | popAccepted);
    final replaceTopInterface = this.replaceTop;
    final replaceData = replaceTopInterface?.data ?? topData;
    if (replaceTopInterface != null) {
      replaceTopInterface.ready <=
          topValid &
              ~this.downstream.ready &
              ~this.upstream.valid &
              readLimiter.requestReady;
    }
    write.en <= pushAccepted & topValid & ~popAccepted;
    write.addr <=
        (occupancy - Const(1, width: countWidth)).slice(addressWidth - 1, 0);
    write.data <= topData;
    read.en <= readIssue;
    read.addr <=
        (occupancy - Const(2, width: countWidth)).slice(addressWidth - 1, 0);
    memoryBinding = this.memoryFunctor(
      clk: localClk,
      reset: localReset,
      writePorts: [write],
      readPorts: [read],
      depth: depth,
      readLatency: memoryReadLatency,
      readUnderWrite: readUnderWrite,
      name: '${name}_memory',
    );

    Sequential(localClk, reset: localReset, resetValues: {
      occupancy: 0,
      topValid: 0,
      topData: 0,
    }, [
      If(pushAccepted & ~popAccepted, then: [occupancy < occupancy + 1]),
      If(popAccepted & ~pushAccepted, then: [occupancy < occupancy - 1]),
      If(pushAccepted, then: [
        topValid < 1,
        topData < this.upstream.data,
      ], orElse: [
        If(replaceAccepted, then: [
          topData < replaceData,
        ], orElse: [
          If(popAccepted, then: [topValid < 0]),
          If(refill.accepted, then: [
            topValid < 1,
            topData < refillData,
          ]),
        ]),
      ]),
    ]);
  }
}
