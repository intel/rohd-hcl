// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ram_lifo_core.dart
// Protocol-neutral stack with a registered top and synchronous backing memory.
//
// 2026 December 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A protocol-neutral stack with a registered top-of-stack cache and
/// synchronous backing memory.
///
/// The parent owns every action. Asserting `push` while [canPush] is high
/// stores `pushData` as the new top. Asserting `pop` while [topValid] is high
/// removes the offered top. Asserting the optional `replaceTop` while
/// [canReplaceTop] is high overwrites the cached top with `replaceTopData`
/// and leaves [occupancy] unchanged. An action offered while its condition is
/// low is ignored, so a parent may drive the actions from a boundary's valid
/// and ready signals.
///
/// The newest entry is held in a register and offered as [topData] while
/// [topValid] is high. The offer is stable until it is popped, pushed over, or
/// replaced. Entries below the top reside in the selected synchronous memory.
/// A taken `pop` that is not paired with a taken `push` and leaves at least
/// one entry issues a memory read. [topValid] then remains low until the
/// response has been buffered and loaded into the cache, so [topValid] can be
/// low while [empty] is low. [canPush] and [canReplaceTop] are low until the
/// cache has been reloaded.
///
/// [canPush] accounts for the slot a same-cycle `pop` releases, so it depends
/// combinationally on `pop`. A `push` paired with a `pop` exchanges the top in
/// place, including while [full], without memory traffic. `push` and `pop`
/// have priority over `replaceTop`, so [canReplaceTop] depends
/// combinationally on both.
///
/// Reset empties the stack, clears the cached top, and cancels any refill.
/// Backing-memory contents are not cleared. There is no flush.
///
/// `ReadyValidRamLifo` attaches this core to ready/valid boundaries.
/// {@category Flow Control}
class RamLifo<LogicType extends Logic> extends Module {
  /// Maximum number of retained entries, including the cached top.
  final int depth;

  /// Binding for entries below the registered top cache.
  final SynchronousMemoryFunctor memoryFunctor;

  /// Required memory collision behavior.
  final SynchronousRamReadUnderWrite readUnderWrite;

  /// Fixed request-to-response latency of the backing memory.
  final int memoryReadLatency;

  /// Resolved backing-memory implementation and effective timing.
  late final SynchronousMemoryBinding memoryBinding;

  /// High when `push` would store `pushData`.
  Logic get canPush => output('canPush');

  /// High when `replaceTop` would overwrite the cached top.
  ///
  /// Null when the stack was created without a `replaceTop` action.
  Logic? get canReplaceTop => tryOutput('canReplaceTop');

  /// High while [topData] offers the cached top entry.
  Logic get topValid => output('topValid');

  /// Cached top entry, meaningful while [topValid] is high.
  late final LogicType topData;

  /// Number of retained entries, including the cached top.
  Logic get occupancy => output('occupancy');

  /// High when no entry is retained.
  Logic get empty => output('empty');

  /// High when [depth] entries are retained.
  Logic get full => output('full');

  /// Selects the backing memory for a stack of this shape.
  ///
  /// [configuration] overrides the scoped memory configuration. A parent that
  /// names itself after the selected implementation can make the same
  /// selection the stack makes when it is given no explicit functor.
  static SynchronousMemoryFunctor selectMemoryFunctor(
    MemoryConfiguration? configuration, {
    required int dataWidth,
    required int depth,
    required int memoryReadLatency,
    required SynchronousRamReadUnderWrite readUnderWrite,
  }) {
    final request = SynchronousMemoryRequest(
      dataWidth: dataWidth,
      addrWidth: max(1, depth.log2Ceil),
      entryCount: depth,
      writePortCount: 1,
      readPortCount: 1,
      maskedWritePorts: const [false],
      readLatency: memoryReadLatency,
      readUnderWrite: readUnderWrite,
    );
    return resolveMemoryConfiguration(configuration).selectFunctor(request);
  }

  /// Creates a memory-backed stack driven by `push`, `pop`, and the optional
  /// `replaceTop` actions.
  ///
  /// [memoryFunctor] binds the backing memory directly. Otherwise
  /// [memoryConfiguration], or the scoped memory configuration, selects it.
  /// `replaceTop` and `replaceTopData` must be supplied together.
  RamLifo({
    required Logic clk,
    required Logic reset,
    required Logic push,
    required LogicType pushData,
    required Logic pop,
    required this.depth,
    Logic? replaceTop,
    LogicType? replaceTopData,
    SynchronousMemoryFunctor? memoryFunctor,
    MemoryConfiguration? memoryConfiguration,
    this.readUnderWrite = SynchronousRamReadUnderWrite.readFirst,
    this.memoryReadLatency = 1,
    super.name = 'ram_lifo',
  })  : memoryFunctor = memoryFunctor ??
            selectMemoryFunctor(
              memoryConfiguration,
              dataWidth: pushData.width,
              depth: depth,
              memoryReadLatency: memoryReadLatency,
              readUnderWrite: readUnderWrite,
            ),
        super(
          definitionName: 'RamLifo_D${depth}_'
              'L${memoryReadLatency}_U${readUnderWrite.name}_'
              'S${(memoryFunctor ?? selectMemoryFunctor(
                    memoryConfiguration,
                    dataWidth: pushData.width,
                    depth: depth,
                    memoryReadLatency: memoryReadLatency,
                    readUnderWrite: readUnderWrite,
                  )).identity}_'
              '${payloadShapesIdentity([
                pushData,
                if (replaceTopData != null) replaceTopData,
              ])}_R${replaceTop == null ? 0 : 1}',
        ) {
    if (depth < 1 || memoryReadLatency < 1) {
      throw ArgumentError('depth and memoryReadLatency must be positive.');
    }
    if ((replaceTop == null) != (replaceTopData == null)) {
      throw ArgumentError(
          'replaceTop and replaceTopData must be supplied together.');
    }
    if (replaceTopData != null &&
        !rohdPayloadsCompatible([pushData, replaceTopData],
            ignoreConstantNames: true)) {
      throw ArgumentError('Push and replacement payloads must be compatible.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localPush = addInput('push', push);
    final localPushData = addTypedInput('pushData', pushData);
    final localPop = addInput('pop', pop);
    final localReplaceTop =
        replaceTop == null ? null : addInput('replaceTop', replaceTop);

    final addressWidth = max(1, depth.log2Ceil);
    final countWidth = max(1, (depth + 1).log2Ceil);
    final cachedTop = localPushData.cloneTyped(name: '${name}_top_data');
    final cachedTopValid = Logic(name: '${name}_top_valid');
    final localReplaceTopData = replaceTopData == null
        ? cachedTop
        : addTypedInput('replaceTopData', replaceTopData);
    addOutput('canPush');
    addOutput('topValid') <= cachedTopValid;
    topData = addTypedPayloadOutput(this, 'topData', localPushData);
    topData <= cachedTop;
    addOutput('occupancy', width: countWidth);
    addOutput('empty');
    addOutput('full');
    empty <= occupancy.eq(0);
    full <= occupancy.eq(depth);

    final write = DataPortInterface(localPushData.width, addressWidth);
    final read = SynchronousReadDataPortInterface(
      localPushData.width,
      addressWidth,
    );
    final refill = ReadyAndValidInterface<Logic>(
      Logic(width: localPushData.width, name: '${name}_refill'),
    );
    ReadResponseBuffer<Logic>(
      clk: localClk,
      reset: localReset,
      responseValid: read.valid,
      responseData: read.data,
      downstream: refill,
      name: '${name}_refill_buffer',
    );
    final refillData = localPushData.cloneTyped(name: '${name}_refill_data')
      ..gets(refill.data);
    refill.ready <= ~cachedTopValid;

    final pushTaken = (localPush & canPush).named('${name}_push_taken');
    final popTaken = (localPop & cachedTopValid).named('${name}_pop_taken');
    final moreThanOneEntry = occupancy
        .gt(Const(1, width: countWidth))
        .named('${name}_more_than_one_entry');
    final needsRefill = (popTaken & ~pushTaken & moreThanOneEntry)
        .named('${name}_needs_refill');
    final readLimiter = OutstandingRequestLimiter(
      clk: localClk,
      reset: localReset,
      requestRequested: needsRefill,
      responseValid: read.valid,
      maximumOutstanding: 1,
      name: '${name}_read_limiter',
    );
    // Entries remain but none is cached: the next top is still on its way.
    final refilling = (~cachedTopValid & ~empty).named('${name}_refilling');
    canPush <=
        readLimiter.requestReady &
            ~refilling &
            (occupancy.lt(depth) | popTaken);
    Logic replaceTaken = Const(0);
    if (localReplaceTop != null) {
      final canReplace = addOutput('canReplaceTop')
        ..gets(
            cachedTopValid & readLimiter.requestReady & ~pushTaken & ~popTaken);
      replaceTaken =
          (localReplaceTop & canReplace).named('${name}_replace_top_taken');
    }

    // A push over a retained top spills that top to the slot beneath it.
    write.en <= pushTaken & cachedTopValid & ~popTaken;
    write.addr <=
        (occupancy - Const(1, width: countWidth)).slice(addressWidth - 1, 0);
    write.data <= cachedTop;
    read.en <= readLimiter.requestIssued;
    read.addr <=
        (occupancy - Const(2, width: countWidth)).slice(addressWidth - 1, 0);
    memoryBinding = this.memoryFunctor(
      clk: localClk,
      reset: localReset,
      writePorts: [write],
      readPorts: [read],
      entryCount: depth,
      readLatency: memoryReadLatency,
      readUnderWrite: readUnderWrite,
      name: '${name}_memory',
    );

    Sequential(localClk, reset: localReset, resetValues: {
      occupancy: 0,
      cachedTopValid: 0,
      cachedTop: 0,
    }, [
      If(pushTaken & ~popTaken, then: [occupancy < occupancy + 1]),
      If(popTaken & ~pushTaken, then: [occupancy < occupancy - 1]),
      If(pushTaken, then: [
        cachedTopValid < 1,
        cachedTop < localPushData,
      ], orElse: [
        If(replaceTaken, then: [
          cachedTop < localReplaceTopData,
        ], orElse: [
          If(popTaken, then: [cachedTopValid < 0]),
          If(refill.accepted, then: [
            cachedTopValid < 1,
            cachedTop < refillData,
          ]),
        ]),
      ]),
    ]);
  }
}
