// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// shared_pool_credit_async_fifo_bridge.dart
// Independent-clock transport for one shared credit capacity across pools.
//
// 2026 August 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Crosses pool-tagged traffic through independent egress FIFO paths.
///
/// The write domain owns aggregate capacity in one occupancy ledger while each
/// pool receives a forward asynchronous FIFO of [depth] entries. The ledger
/// limits aggregate accepted traffic to [depth], so physical per-pool storage
/// does not create additional credit capacity. This allows a ready pool to
/// drain independently when another pool's head item is stalled.
///
/// Read-domain acceptance writes a consumed-pool bit vector into one reverse
/// asynchronous FIFO, so `upstream.creditReturn` pulses every attributed pool
/// after synchronization. Several pools accepted on the same read edge are
/// returned together. An accepted read is blocked when that FIFO is full,
/// preventing returned credits from being lost.
///
/// A reset flushes in-flight payloads and returns in its affected domain.
/// External credit provisioning must restart after either-domain reset.
/// {@category Flow Control}
class SharedPoolCreditAsyncFifoBridge<LogicType extends Logic> extends Module {
  /// Number of pools that share [depth] entries.
  final int poolCount;

  /// Aggregate payload capacity shared by every pool.
  final int depth;

  /// Reverse pool-return vector capacity, measured in read-domain batches.
  final int returnDepth;

  /// Credit-controlled input in the write clock domain.
  late final MultiPoolCreditInterface<LogicType> upstream;

  /// One irrevocable output in the read clock domain for every pool.
  late final List<IrrevocableReadyValidInterface<LogicType>> downstreams;

  /// High when valid in-range traffic arrives while shared capacity is full.
  Logic get overflow => output('overflow');

  /// High when valid traffic selects no configured pool.
  Logic get invalidPool => output('invalidPool');

  /// Creates a shared-capacity multi-pool CDC bridge.
  SharedPoolCreditAsyncFifoBridge(
      {required Logic writeClk,
      required Logic readClk,
      required Logic writeReset,
      required Logic readReset,
      required MultiPoolCreditInterface<LogicType> upstream,
      required List<ReadyValidInterface<LogicType>> downstreams,
      required this.depth,
      int? returnDepth,
      int syncStages = 2,
      String name = 'shared_pool_credit_async_fifo_bridge'})
      : poolCount = downstreams.length,
        returnDepth = returnDepth ?? depth,
        super(
            definitionName: 'SharedPoolCreditAsyncFifoBridge_P'
                '${downstreams.length}_D${depth}_R${returnDepth ?? depth}_'
                'S${syncStages}_W${upstream.data.width}_'
                '${payloadShapesIdentity([
                  upstream.data,
                  ...downstreams.map((port) => port.data)
                ])}',
            name: name) {
    if (poolCount < 1) {
      throw ArgumentError.value(
          downstreams, 'downstreams', 'Must not be empty.');
    }
    if (upstream.poolCount != poolCount) {
      throw ArgumentError('Upstream poolCount (${upstream.poolCount}) must '
          'match downstream count ($poolCount).');
    }
    if (downstreams.any((port) => !rohdPayloadsCompatible(
        [upstream.data, port.data],
        ignoreConstantNames: true))) {
      throw ArgumentError('CDC bridge payload shapes must be compatible.');
    }
    for (final fifoDepth in [depth, this.returnDepth]) {
      if (fifoDepth < 1) {
        throw ArgumentError.value(
            fifoDepth, 'depth', 'Async FIFO depths must be positive.');
      }
    }

    final localWriteClk = addInput('writeClk', writeClk);
    final localReadClk = addInput('readClk', readClk);
    final localWriteReset = addInput('writeReset', writeReset);
    final localReadReset = addInput('readReset', readReset);
    addOutput('overflow');
    addOutput('invalidPool');
    this.upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    this.downstreams = UnmodifiableListView([
      for (var pool = 0; pool < poolCount; pool++)
        addPairInterfaceFrom(
          IrrevocableReadyValidInterface<LogicType>(
              downstreams[pool].data.cloneTyped()),
          downstreams[pool],
          PairRole.provider,
          uniquify: (original) => 'downstream_${pool}_$original',
        )
    ]);

    final selectedPool = List.generate(
        poolCount,
        (pool) => this
            .upstream
            .pool
            .eq(Const(pool, width: this.upstream.pool.width))
            .named('${name}_selected_pool_$pool'));
    final poolIsValid =
        selectedPool.rconcat().or().named('${name}_pool_is_valid');
    final returnWrite = Logic(name: '${name}_return_write');
    final returnRead = Logic(name: '${name}_return_read');
    final returnWriteData =
        Logic(name: '${name}_return_pools', width: poolCount);
    final returns = AsyncFifo(
        writeClk: localReadClk,
        readClk: localWriteClk,
        writeReset: localReadReset,
        readReset: localWriteReset,
        writeEnable: returnWrite,
        writeData: returnWriteData,
        readEnable: returnRead,
        depth: this.returnDepth,
        syncStages: syncStages,
        name: '${name}_returns');
    final occupancyWidth = max(1, (depth + 1).log2Ceil);
    final occupancy = Logic(name: '${name}_occupancy', width: occupancyWidth);
    final capacityAvailable = occupancy
        .lt(Const(depth, width: occupancyWidth))
        .named('${name}_capacity_available');
    final accepted = Logic(name: '${name}_accepted');
    final returnAvailable = (~returns.empty).named('${name}_return_available');
    Logic selectedForwardFull = Const(0);
    final downstreamAccepted = <Logic>[];

    for (var pool = 0; pool < poolCount; pool++) {
      final poolWrite = Logic(name: '${name}_forward_write_$pool');
      final poolRead = Logic(name: '${name}_forward_read_$pool');
      final forward = AsyncFifo(
          writeClk: localWriteClk,
          readClk: localReadClk,
          writeReset: localWriteReset,
          readReset: localReadReset,
          writeEnable: poolWrite,
          writeData: this.upstream.data,
          readEnable: poolRead,
          depth: depth,
          syncStages: syncStages,
          name: '${name}_forward_$pool');
      final acceptedForPool =
          (this.downstreams[pool].ready & ~forward.empty & ~returns.full)
              .named('${name}_downstream_accepted_$pool');
      final selectedFull = (selectedPool[pool] & forward.full)
          .named('${name}_selected_forward_full_$pool');
      poolWrite <= accepted & selectedPool[pool];
      poolRead <= acceptedForPool;
      this.downstreams[pool].valid <= ~forward.empty & ~returns.full;
      this.downstreams[pool].data <= forward.readData;
      selectedForwardFull = (selectedForwardFull | selectedFull)
          .named('${name}_selected_forward_full_through_pool_$pool');
      downstreamAccepted.add(acceptedForPool);
    }

    selectedForwardFull =
        selectedForwardFull.named('${name}_selected_forward_full');
    final acceptedVector =
        downstreamAccepted.rconcat().named('${name}_downstream_accepts');
    final returnedVector = mux(
      returnAvailable,
      returns.readData,
      Const(0, width: poolCount),
    ).named('${name}_returned_pools');
    final returnedCount =
        Count(returnedVector).count.named('${name}_returned_count');
    final occupancyUpdateWidth = max(occupancyWidth, returnedCount.width) + 1;
    final occupancyAfterAccept = (occupancy.zeroExtend(occupancyUpdateWidth) +
            accepted.zeroExtend(occupancyUpdateWidth))
        .named('${name}_occupancy_after_accept');
    final nextOccupancy =
        (occupancyAfterAccept - returnedCount.zeroExtend(occupancyUpdateWidth))
            .named('${name}_next_occupancy');
    final blockedByCapacityOrSelection =
        (~capacityAvailable | selectedForwardFull)
            .named('${name}_blocked_by_capacity_or_selection');
    returnWriteData <= acceptedVector;
    accepted <=
        this.upstream.valid &
            poolIsValid &
            capacityAvailable &
            ~selectedForwardFull;
    overflow <=
        this.upstream.valid & poolIsValid & blockedByCapacityOrSelection;
    invalidPool <= this.upstream.valid & ~poolIsValid;
    returnWrite <= acceptedVector.or();
    returnRead <= returnAvailable;
    this.upstream.creditReturn <= returnedVector;

    Sequential(localWriteClk, reset: localWriteReset, resetValues: {
      occupancy: 0
    }, [
      If(accepted | returnAvailable, then: [
        occupancy < nextOccupancy.getRange(0, occupancyWidth),
      ])
    ]);
  }
}
