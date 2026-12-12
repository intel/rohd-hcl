// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// nonblocking_cache.dart
// Transactional cache with tagged refills and per-miss request replay.
//
// 2026 December 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

String _arraySuffix(MemoryArrayFunctor<Logic>? array) => array == null
    ? ''
    : '${array.identity}_L${array.capabilities.readLatency}_';

/// A single-client set-associative cache with hit-under-miss service.
///
/// Resident operations are serialized. Read-through and write-allocate misses
/// reserve a tagged backing read and leave the resident engine available.
/// Same-line backing operations share a read and replay in acceptance order.
/// The first response reports a miss with the fetched pre-operation line;
/// later merged responses report hits on the preceding operations' results.
/// A victim must transfer on the eviction channel before it is overwritten.
/// Reset the backing peer with the cache or drain old refills before reuse.
/// {@category Memory}
@experimental
class NonblockingCache<T extends Logic, M extends Logic, C extends Logic,
        R extends Logic> extends Module
    implements CacheTransactionCore<T, M, C, R> {
  @override
  final List<CacheTransactionPort<T, M, C, R>> ports;

  @override
  final CacheTransactionCapabilities capabilities;

  /// Packed resident line-data implementation (one array per set in RTL).
  final MemoryArrayFunctor<Logic> dataMemory;

  /// Cycles from a resident array read to its data in RTL and model modes.
  int get dataReadLatency => dataMemory.capabilities.readLatency;

  /// The backing peer offered an unissued or duplicate return.
  Logic get unexpectedRefill => output('unexpectedRefill');

  /// Creates a round-robin cache with fixed-latency resident data reads.
  ///
  /// [missCapacity] bounds distinct outstanding block reads; [maximumMerges]
  /// includes the first waiter. [acceptRefill] defaults to always accepting
  /// expected returns. A model configuration replaces the resident engine and
  /// payload storage without changing the externally visible schedule.
  /// [dataMemory] defaults to one-cycle inferred SRAM. It must support one
  /// read and one write port, at most one enabled access per set on an edge.
  /// It does not change the combinational tag or metadata lookup contract.
  NonblockingCache({
    required Logic clk,
    required Logic reset,
    required CacheTransactionPort<T, M, C, R> port,
    required CacheRefillPorts<T, M> backing,
    required int setCount,
    required int waysPerSet,
    required int missCapacity,
    required int maximumMerges,
    Logic? acceptRefill,
    MemoryArrayFunctor<Logic>? dataMemory,
    MemoryConfiguration? memoryConfiguration,
    super.name = 'nonblocking_cache',
  })  : dataMemory = dataMemory ?? inferredSramArray<Logic>(),
        ports = List.unmodifiable([port]),
        capabilities = CacheTransactionCapabilities(
          operations: CacheTransactionOperation.values.toSet(),
          extensionOperations: {
            for (final op in CacheBackingOperation.values) op.code
          },
          maxOutstanding: missCapacity * maximumMerges + 1,
          responseOrdering: CacheTransactionOrdering.outOfOrder,
          sameBlockOrdering: CacheSameBlockOrdering.acceptanceOrder,
          sameCycleOrdering: CacheSameCycleOrdering.lowerPortFirst,
          supportsMaskedUpdates: true,
          reportsInvalidations: true,
        ),
        super(
            definitionName: schemaQualifiedDefinitionName(
                'NonblockingCache_S${setCount}_W${waysPerSet}_'
                'N${missCapacity}_M${maximumMerges}_'
                '${_arraySuffix(dataMemory)}'
                '${resolveMemoryConfiguration(
                  memoryConfiguration,
                ).backing.name}_'
                '${acceptRefill == null ? 'always' : 'gated'}_',
                [
              port.requests.data,
              port.responses.data,
              port.evictions.data
            ])) {
    capabilities.validatePort(port);
    this.dataMemory.validateAccess(
        readPortCount: 1,
        writePortCount: 1,
        readLatency: dataReadLatency,
        maxConcurrentReads: 1,
        maxConcurrentWrites: 1,
        maxConcurrentAccesses: 1);
    final schema = port.requests.data;
    final line = backing.responses.data.data;
    if (missCapacity < 1 ||
        maximumMerges < 1 ||
        setCount < 1 ||
        (setCount & (setCount - 1)) != 0 ||
        waysPerSet < 1 ||
        schema.address.width < (setCount - 1).bitLength ||
        schema.address.width != backing.requests.data.data.width ||
        !sameRohdPayloadShape(schema.data, line.data) ||
        !sameRohdPayloadShape(schema.lineMetadata, line.lineMetadata)) {
      throw ArgumentError('Invalid cache geometry or backing line schema.');
    }
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    final local = addInterfacePorts(port,
        inputTags: [PairDirection.fromProvider],
        outputTags: [PairDirection.fromConsumer]);
    final reads = addInterfacePorts(backing,
        inputTags: [PairDirection.fromConsumer],
        outputTags: [PairDirection.fromProvider],
        uniquify: (s) => 'backing_$s');
    final staged = port.clone();
    final adapter = CacheTransactionAdapter(
        clk: clk,
        reset: reset,
        requests: local.requests,
        responses: local.responses,
        evictions: local.evictions,
        cache: staged,
        maxOutstanding: capabilities.maxOutstanding);
    local.tokenConflict <= adapter.duplicateRequest;
    staged.tokenConflict <= Const(0);

    final tagWidth = max(1, (missCapacity - 1).bitLength);
    final selected = Logic(name: 'replayTag', width: tagWidth);
    final acquire = Logic();
    final release = Logic();
    final incoming = staged.requests.data;
    final busy = Logic(name: 'residentBusy');
    final draining = Logic(name: 'drainingReplay');
    final deferred = Logic(name: 'deferredMiss');
    final current = incoming.cloneTyped(name: 'residentClient');
    final waiter = mux(deferred | (busy & ~draining), current, incoming);
    final misses = CacheMissRefillTable(
        clk: clk,
        reset: reset,
        backing: reads,
        blockAddress: waiter.address,
        acquire: acquire,
        selectedTag: selected,
        release: release,
        capacity: missCapacity,
        maximumMerges: maximumMerges,
        acceptRefill: acceptRefill == null
            ? Const(1)
            : addInput('acceptRefill', acceptRefill),
        memoryConfiguration: memoryConfiguration);
    addOutput('unexpectedRefill') <= misses.unexpectedRefill;

    final waiting = [
      for (var i = 0; i < missCapacity; i++)
        Fifo<Logic>(clk, reset,
            writeEnable: misses.acquired & misses.acquiredTag.eq(i),
            writeData: waiter.packed,
            depth: maximumMerges,
            readEnable: misses.released & selected.eq(i),
            memoryConfiguration: memoryConfiguration,
            name: 'waiters_$i'),
    ];
    // Both resident implementations operate on bits. Keep the public schemas
    // at the transaction boundary; the behavioral native backends require
    // plain packed fields even when a client declares a structured block.
    final resident = CacheTransactionPort(
        addrWidth: schema.address.width,
        tokenWidth: schema.token.width,
        operationWidth: schema.operation.width,
        dataSchema: Logic(width: schema.data.width),
        writeMaskWidth: schema.writeMask.width,
        lineMetadataSchema: Logic(width: schema.lineMetadata.width),
        contextSchema: Logic(width: schema.context.width),
        resultSchema: Logic(width: port.responses.data.result.width),
        evictionCauseWidth: port.evictions.data.cause.width);
    if (resolveMemoryConfiguration(memoryConfiguration).backing ==
        MemoryBacking.model) {
      // Only built-in resident operations reach this engine. Its private
      // backing store is never the source of a refill.
      CacheModel<Logic, Logic, Logic, Logic>.serialized(
          clk: clk,
          reset: reset,
          ports: [resident],
          setCount: setCount,
          waysPerSet: waysPerSet,
          dataReadLatency: dataReadLatency,
          backingStore: CacheModelBackingStore(
              addrWidth: schema.address.width,
              dataWidth: schema.data.width,
              metadataWidth: schema.lineMetadata.width));
    } else {
      SerializedCache(
          clk: clk,
          reset: reset,
          ports: [resident],
          setCount: setCount,
          waysPerSet: waysPerSet,
          dataMemory: this.dataMemory,
          memoryConfiguration: memoryConfiguration);
    }

    final heldTag = Logic(name: 'drainingTag', width: tagWidth);
    final first = Logic(name: 'installingFirst');
    final haveRefill = misses.completedTags.or();
    Logic priorityTag = Const(0, width: tagWidth);
    for (var i = missCapacity - 1; i >= 0; i--) {
      priorityTag =
          mux(misses.completedTags[i], Const(i, width: tagWidth), priorityTag);
    }
    selected <= mux(draining, heldTag, priorityTag);
    var packedHead = waiting.last.readData;
    for (var i = missCapacity - 2; i >= 0; i--) {
      packedHead = mux(selected.eq(i), waiting[i].readData, packedHead);
    }
    // The native FIFO models store packed words. Recover the exact request
    // schema before inspecting fields or connecting the resident port.
    final head = incoming.cloneTyped(name: 'replayHead')..gets(packedHead);
    final replay = haveRefill & ~busy;
    final install = replay & ~draining;
    final work = mux(replay, head, incoming);
    final readThrough = CacheBackingOperation.readThrough.code;
    final writeAllocate = CacheBackingOperation.writeAllocate.code;
    final extension = incoming.operation.eq(readThrough) |
        incoming.operation.eq(writeAllocate);
    final idleIngress = ~busy & ~haveRefill & ~deferred & staged.requests.valid;
    final merge = idleIngress & misses.pendingBlock & extension;
    final issue = resident.requests;
    issue.valid <= ~reset & (replay | (idleIngress & ~misses.pendingBlock));
    final width = work.operation.width;
    Logic operation(CacheTransactionOperation op) =>
        Const(op.code, width: width);
    final writing = work.operation.eq(writeAllocate);
    issue.data.operation <=
        mux(
            install,
            operation(CacheTransactionOperation.fill),
            mux(
                writing,
                operation(CacheTransactionOperation.update),
                mux(
                    work.operation.eq(readThrough),
                    operation(CacheTransactionOperation.lookup),
                    work.operation)));
    issue.data.address <= work.address;
    issue.data.token <= work.token;
    issue.data.context <= work.context.packed;
    issue.data.writeMask <= work.writeMask;
    final fetched = misses.selectedLine;
    issue.data.data <=
        mux(
            install,
            mux(writing, work.mergeWriteData(fetched.data),
                fetched.data.packed),
            work.data.packed);
    issue.data.lineMetadata <=
        mux(install & ~writing, fetched.lineMetadata.packed,
            work.lineMetadata.packed);

    final result = resident.responses;
    final probeMiss = busy &
        ~draining &
        (current.operation.eq(readThrough) |
            current.operation.eq(writeAllocate)) &
        result.data.status.eq(CacheTransactionStatus.miss.code);
    final missed = result.valid & probeMiss;
    acquire <= merge | missed | deferred;
    // Retain a miss that could not allocate, but release the resident engine
    // so completed groups can drain and make room for it.
    deferred <= flop(clk, (missed | deferred) & ~misses.acquired, reset: reset);
    result.ready <= probeMiss | staged.responses.ready;
    final dispatchClient = issue.accepted & ~replay;
    staged.requests.ready <= (merge & misses.acquired) | dispatchClient;
    current <= flop(clk, incoming, en: dispatchClient, reset: reset);
    staged.responses.valid <= result.valid & ~probeMiss;
    final response = staged.responses.data;
    response.token <= result.data.token;
    response.context <= result.data.context;
    response.result <= result.data.result;
    response.status <=
        mux(
            first,
            Const(CacheTransactionStatus.miss.code,
                width: response.status.width),
            result.data.status);
    response.data <= mux(first, fetched.data.packed, result.data.data);
    response.lineMetadata <=
        mux(first, fetched.lineMetadata.packed, result.data.lineMetadata);
    staged.evictions.valid <= resident.evictions.valid;
    staged.evictions.data <= resident.evictions.data.packed;
    resident.evictions.ready <= staged.evictions.ready;

    release <= draining & result.accepted;
    busy <= flop(clk, issue.accepted | (busy & ~result.accepted), reset: reset);
    final startGroup = issue.accepted & install;
    heldTag <= flop(clk, selected, en: startGroup, reset: reset);
    draining <=
        flop(clk, startGroup | (draining & ~misses.reclaimed), reset: reset);
    first <= flop(clk, startGroup | (first & ~result.accepted), reset: reset);
  }
}
