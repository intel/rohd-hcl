// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// shared_pool_credit_to_ready_valid_adapter.dart
// Single-clock shared-capacity multi-pool credit conversion.
//
// 2026 July 31
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Elaborates whether a selected pool may consume shared capacity.
///
/// The adapter retains the aggregate capacity safety check. A generator may
/// only restrict that admission, using per-pool occupancy or its own
/// transfer-gated state. Stateful policies must advance only when [accepted]
/// is high.
typedef SharedPoolAdmissionGenerator = Logic Function(
    {required List<Logic> poolSelected,
    required List<Logic> poolOccupancies,
    required Logic capacityAvailable,
    required Logic accepted,
    required Logic clk,
    required Logic reset,
    required String name});

/// Admits every valid pool selection with available aggregate capacity.
Logic sharedCapacityAdmissionGenerator(
        {required List<Logic> poolSelected,
        required List<Logic> poolOccupancies,
        required Logic capacityAvailable,
        required Logic accepted,
        required Logic clk,
        required Logic reset,
        required String name}) =>
    Const(1);

/// Creates a policy that limits each pool to its corresponding occupancy quota.
///
/// This is a strict quota policy: unused entries reserved by one pool are not
/// borrowed by another. Policies that reclaim unused reservations can be
/// supplied through [SharedPoolAdmissionGenerator].
SharedPoolAdmissionGenerator perPoolQuotaAdmissionGenerator(List<int> quotas) =>
    (
        {required poolSelected,
        required poolOccupancies,
        required capacityAvailable,
        required accepted,
        required clk,
        required reset,
        required name}) {
      if (quotas.length != poolSelected.length ||
          quotas.length != poolOccupancies.length ||
          quotas.any((quota) => quota < 1)) {
        throw ArgumentError.value(quotas, 'quotas',
            'Must provide one positive quota for every pool.');
      }
      Logic admitted = Const(0);
      for (var pool = 0; pool < quotas.length; pool++) {
        admitted = admitted |
            (poolSelected[pool] &
                poolOccupancies[pool].lt(
                    Const(quotas[pool], width: poolOccupancies[pool].width)));
      }
      return admitted.named('${name}_quota_admitted');
    };

/// Creates quota reservations that inactive pools release to active borrowers.
///
/// A pool refreshes its reservation lease on an accepted transfer. Every other
/// accepted transfer ages that lease by one. Once [leaseTransfers] accepted
/// transfers have occurred without a pool refresh, another pool may borrow its
/// unoccupied quota. This deterministic, transfer-aged lease deliberately
/// keeps policy state transfer-gated.
SharedPoolAdmissionGenerator reclaimableQuotaAdmissionGenerator(
        List<int> quotas,
        {required int leaseTransfers}) =>
    (
        {required poolSelected,
        required poolOccupancies,
        required capacityAvailable,
        required accepted,
        required clk,
        required reset,
        required name}) {
      if (quotas.length != poolSelected.length ||
          quotas.length != poolOccupancies.length ||
          quotas.any((quota) => quota < 1)) {
        throw ArgumentError.value(quotas, 'quotas',
            'Must provide one positive quota for every pool.');
      }
      if (leaseTransfers < 1) {
        throw ArgumentError.value(
            leaseTransfers, 'leaseTransfers', 'Must be at least one.');
      }

      final leaseWidth = max(1, (leaseTransfers + 1).log2Ceil);
      final leaseRemaining = List.generate(
          quotas.length,
          (pool) =>
              Logic(name: '${name}_lease_remaining_$pool', width: leaseWidth));
      Logic admitted = Const(0);
      for (var pool = 0; pool < quotas.length; pool++) {
        Logic otherReservationsReleased = Const(1);
        for (var other = 0; other < quotas.length; other++) {
          if (other == pool) {
            continue;
          }
          final otherHasUnusedQuota = poolOccupancies[other]
              .lt(Const(quotas[other], width: poolOccupancies[other].width))
              .named('${name}_other_has_unused_quota_${pool}_$other');
          final otherQuotaReleased =
              (~otherHasUnusedQuota | leaseRemaining[other].eq(0))
                  .named('${name}_other_quota_released_${pool}_$other');
          otherReservationsReleased =
              (otherReservationsReleased & otherQuotaReleased)
                  .named('${name}_other_reservations_released_${pool}_$other');
        }
        final withinQuota = poolOccupancies[pool]
            .lt(Const(quotas[pool], width: poolOccupancies[pool].width))
            .named('${name}_within_quota_$pool');
        final poolMayBorrowQuota = (withinQuota | otherReservationsReleased)
            .named('${name}_pool_may_borrow_quota_$pool');
        admitted = (admitted | (poolSelected[pool] & poolMayBorrowQuota))
            .named('${name}_admitted_through_pool_$pool');
      }

      Sequential(clk, reset: reset, resetValues: {
        for (final remaining in leaseRemaining) remaining: 0
      }, [
        If(accepted, then: [
          for (var pool = 0; pool < quotas.length; pool++)
            If(poolSelected[pool], then: [
              leaseRemaining[pool] < Const(leaseTransfers, width: leaseWidth),
            ], orElse: [
              If(~leaseRemaining[pool].eq(0), then: [
                leaseRemaining[pool] <
                    leaseRemaining[pool] - Const(1, width: leaseWidth),
              ])
            ])
        ])
      ]);
      return admitted.named('${name}_reclaimable_quota_admitted');
    };

/// Creates a minimum-share policy with reclaimable capacity above each share.
///
/// [minimumShares] reserves only the entries still needed for another pool to
/// reach its minimum occupancy. A selected pool below its own minimum is
/// always admitted when aggregate capacity is available. A pool already at its
/// minimum may borrow only capacity beyond every other pool's remaining
/// minimum-share deficit.
SharedPoolAdmissionGenerator minimumShareAdmissionGenerator(
        List<int> minimumShares,
        {required int totalCapacity}) =>
    (
        {required poolSelected,
        required poolOccupancies,
        required capacityAvailable,
        required accepted,
        required clk,
        required reset,
        required name}) {
      if (minimumShares.length != poolSelected.length ||
          minimumShares.length != poolOccupancies.length ||
          minimumShares.any((share) => share < 0) ||
          minimumShares.fold(0, (sum, share) => sum + share) > totalCapacity) {
        throw ArgumentError.value(minimumShares, 'minimumShares',
            'Must fit capacity and provide one non-negative share per pool.');
      }

      Logic totalOccupancy = Const(0, width: poolOccupancies.first.width);
      for (final occupancy in poolOccupancies) {
        totalOccupancy =
            (totalOccupancy + occupancy).zeroExtend(totalOccupancy.width);
      }
      final freeSlots =
          Const(totalCapacity, width: totalOccupancy.width) - totalOccupancy;
      // With same-cycle refill enabled, a full adapter has one newly freed
      // slot even though the registered occupancy still reports full.
      final refillOnlyCapacity = (capacityAvailable & freeSlots.eq(0))
          .named('${name}_refill_only_capacity');
      final availableSlots =
          mux(refillOnlyCapacity, Const(1, width: freeSlots.width), freeSlots)
              .named('${name}_available_slots');
      Logic admitted = Const(0);
      for (var pool = 0; pool < minimumShares.length; pool++) {
        Logic otherDeficits = Const(0, width: availableSlots.width);
        for (var other = 0; other < minimumShares.length; other++) {
          if (other == pool) {
            continue;
          }
          final occupancy = poolOccupancies[other];
          final belowMinimum = occupancy
              .lt(Const(minimumShares[other], width: occupancy.width))
              .named('${name}_below_minimum_${pool}_$other');
          final missingMinimumShare =
              (Const(minimumShares[other], width: occupancy.width) - occupancy)
                  .named('${name}_missing_minimum_share_${pool}_$other');
          final deficit = mux(belowMinimum, missingMinimumShare,
                  Const(0, width: occupancy.width))
              .named('${name}_deficit_${pool}_$other');
          otherDeficits =
              (otherDeficits + deficit).zeroExtend(otherDeficits.width);
        }
        final belowOwnMinimum = poolOccupancies[pool]
            .lt(Const(minimumShares[pool], width: poolOccupancies[pool].width))
            .named('${name}_below_own_minimum_$pool');
        final poolMayUseSharedCapacity =
            (belowOwnMinimum | availableSlots.gt(otherDeficits))
                .named('${name}_pool_may_use_shared_capacity_$pool');
        admitted = (admitted | (poolSelected[pool] & poolMayUseSharedCapacity))
            .named('${name}_admitted_through_pool_$pool');
      }
      return admitted.named('${name}_minimum_share_admitted');
    };

/// Converts pool-tagged credits into channels with one shared capacity budget.
///
/// Every pool has an ordered output FIFO, but all pools share [totalCapacity].
/// A valid input is accepted only when the aggregate occupancy is below that
/// limit. This avoids head-of-line blocking at egress while allowing any pool
/// to consume capacity released by another. A pool has no reservation: a busy
/// pool may occupy every entry.
///
/// [debit] identifies the pool of an accepted input. [capacityExhausted]
/// identifies a rejected valid input when the shared capacity is full, while
/// [invalidPool] identifies an out-of-range pool selection.
/// {@category Flow Control}
class SharedPoolCreditToReadyValidAdapter<LogicType extends Logic>
    extends Module {
  /// Number of independently routed output pools.
  final int poolCount;

  /// Total entries available across all pools.
  final int totalCapacity;

  /// Whether a downstream dequeue may admit one input in the same cycle.
  final bool allowSameCycleRefill;

  /// Credit-controlled upstream input.
  late final MultiPoolCreditInterface<LogicType> upstream;

  /// Per-pool irrevocable ready/valid outputs.
  late final List<IrrevocableReadyValidInterface<LogicType>> downstreams;

  /// One-hot accepted-send event vector for per-pool accounting.
  Logic get debit => output('debit');

  /// Aggregate number of buffered items across all pools.
  Logic get occupancy => output('occupancy');

  /// High for a valid input rejected because shared capacity is full.
  Logic get capacityExhausted => output('capacityExhausted');

  /// High for a valid input selecting an out-of-range pool.
  Logic get invalidPool => output('invalidPool');

  /// High for a valid in-range input rejected by `admissionGenerator`.
  Logic get policyBlocked => output('policyBlocked');

  /// Creates a shared-capacity credit adapter.
  SharedPoolCreditToReadyValidAdapter(
      {required Logic clk,
      required Logic reset,
      required MultiPoolCreditInterface<LogicType> upstream,
      required List<ReadyValidInterface<LogicType>> downstreams,
      required this.totalCapacity,
      this.allowSameCycleRefill = false,
      SharedPoolAdmissionGenerator admissionGenerator =
          sharedCapacityAdmissionGenerator,
      String name = 'shared_pool_credit_to_ready_valid_adapter'})
      : poolCount = downstreams.length,
        super(
            definitionName: 'SharedPoolCreditToReadyValidAdapter_N'
                '${downstreams.length}_C${totalCapacity}_'
                '${upstream.data.name}_${payloadShapeIdentity(upstream.data)}_'
                '${downstreams.map((port) {
              final shape = payloadShapeIdentity(port.data);
              return '${shape.length}_$shape';
            }).join('_')}',
            name: name) {
    if (poolCount < 1) {
      throw ArgumentError.value(
          downstreams, 'downstreams', 'Must not be empty.');
    }
    if (totalCapacity < 1) {
      throw ArgumentError.value(
          totalCapacity, 'totalCapacity', 'Must be at least one.');
    }
    if (upstream.poolCount != poolCount) {
      throw ArgumentError(
          'Upstream poolCount (${upstream.poolCount}) must match '
          'downstreams length ($poolCount).');
    }
    if (downstreams.any((port) => !rohdPayloadsCompatible(
        [upstream.data, port.data],
        ignoreConstantNames: true))) {
      throw ArgumentError('Adapter payload shapes must be compatible.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final occupancyWidth = max(1, (totalCapacity + 1).log2Ceil);
    addOutput('debit', width: poolCount);
    addOutput('occupancy', width: occupancyWidth);
    addOutput('capacityExhausted');
    addOutput('invalidPool');
    addOutput('policyBlocked');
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
            .eq(Const(pool, width: max(1, poolCount.log2Ceil)))
            .named('${name}_selected_pool_$pool'));
    final poolIsValid =
        selectedPool.rconcat().or().named('${name}_pool_is_valid');
    final dequeueEvents =
        List.generate(poolCount, (pool) => Logic(name: 'dequeue_$pool'));
    final fifoOccupancies = <Logic>[];
    final debitBits =
        List.generate(poolCount, (pool) => Logic(name: 'debit_$pool'));
    final creditReturnBits =
        List.generate(poolCount, (pool) => Logic(name: 'credit_return_$pool'));

    final totalOccupancy =
        Logic(name: 'total_occupancy', width: occupancyWidth);
    final capacityExhaustedBeforeDequeue =
        (~totalOccupancy.lt(Const(totalCapacity, width: occupancyWidth)))
            .named('${name}_capacity_exhausted_before_dequeue');
    final refillAvailable =
        (allowSameCycleRefill ? dequeueEvents.rconcat().or() : Const(0))
            .named('${name}_refill_available');
    final capacityAvailable =
        (~capacityExhaustedBeforeDequeue | refillAvailable)
            .named('${name}_capacity_available');
    final accepted = Logic(name: '${name}_accepted');
    final writeEnables = <Logic>[];
    for (var pool = 0; pool < poolCount; pool++) {
      final writeData = this.upstream.data.cloneTyped();
      final writeEnable = Logic(name: '${name}_write_enable_$pool');
      writeEnables.add(writeEnable);
      final readEnable = Logic(name: '${name}_read_enable_$pool');
      final fifo = Fifo<LogicType>(localClk, localReset,
          writeEnable: writeEnable,
          readEnable: readEnable,
          writeData: writeData,
          depth: totalCapacity,
          generateOccupancy: true,
          name: '${name}_fifo_$pool');
      final downstreamAccepted = (this.downstreams[pool].ready & ~fifo.empty)
          .named('${name}_downstream_accepted_$pool');
      dequeueEvents[pool] <= downstreamAccepted;
      writeData <= this.upstream.data;
      readEnable <= downstreamAccepted;
      this.downstreams[pool].valid <= ~fifo.empty;
      this.downstreams[pool].data <= fifo.readData;
      debitBits[pool] <= writeEnable;
      creditReturnBits[pool] <= downstreamAccepted;
      fifoOccupancies.add(fifo.occupancy!
          .zeroExtend(occupancyWidth)
          .named('${name}_fifo_occupancy_$pool'));
    }

    final aggregateOccupancy = fifoOccupancies
        .reduce((sum, poolOccupancy) =>
            (sum + poolOccupancy).zeroExtend(occupancyWidth))
        .named('${name}_aggregate_occupancy');
    totalOccupancy <= aggregateOccupancy;
    final policyAdmits = admissionGenerator(
            poolSelected: selectedPool,
            poolOccupancies: fifoOccupancies,
            capacityAvailable: capacityAvailable,
            accepted: accepted,
            clk: localClk,
            reset: localReset,
            name: name)
        .named('${name}_policy_admits');
    if (policyAdmits.width != 1) {
      throw ArgumentError.value(admissionGenerator, 'admissionGenerator',
          'Must produce a one-bit admission decision.');
    }
    final admissionAvailable =
        (capacityAvailable & policyAdmits).named('${name}_admission_available');
    accepted <= this.upstream.valid & poolIsValid & admissionAvailable;
    for (var pool = 0; pool < poolCount; pool++) {
      writeEnables[pool] <=
          this.upstream.valid &
              selectedPool[pool] &
              poolIsValid &
              admissionAvailable;
    }
    occupancy <= totalOccupancy;
    capacityExhausted <= this.upstream.valid & poolIsValid & ~capacityAvailable;
    invalidPool <= this.upstream.valid & ~poolIsValid;
    policyBlocked <=
        this.upstream.valid & poolIsValid & capacityAvailable & ~policyAdmits;
    debit <= debitBits.rconcat();
    this.upstream.creditReturn <= creditReturnBits.rconcat();
  }
}
