// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_pool_credit_to_ready_valid_adapter.dart
// Single-clock independent-pool credit to ready/valid conversion.
//
// 2026 July 31
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Converts independent credit pools into independently buffered channels.
///
/// A valid upstream item selects one pool through
/// [MultiPoolCreditInterface.pool]. Each pool owns a FIFO of [depthPerPool]
/// entries and a corresponding downstream ready/valid channel. An exhausted
/// pool cannot block transfers for another pool. Every accepted downstream
/// item returns one credit to that item's pool.
///
/// [debit] is one-hot-or-zero and identifies accepted upstream traffic. It is
/// exposed for ROHD-VF multi-pool accounting. [overflow] identifies valid
/// transfers targeting a full pool; [invalidPool] identifies a valid transfer
/// whose pool index is outside the configured range.
/// {@category Flow Control}
class MultiPoolCreditToReadyValidAdapter<LogicType extends Logic>
    extends Module {
  /// Number of independent pools.
  final int poolCount;

  /// Storage capacity allocated to every pool.
  final int depthPerPool;

  /// Optional per-pool capacities overriding [depthPerPool].
  final List<int> poolDepths;

  /// Credit-controlled upstream input.
  late final MultiPoolCreditInterface<LogicType> upstream;

  /// Per-pool irrevocable ready/valid outputs.
  late final List<IrrevocableReadyValidInterface<LogicType>> downstreams;

  /// One-hot accepted-send event vector for credit accounting.
  Logic get debit => output('debit');

  /// One-hot invalid-send-to-full-pool vector.
  Logic get overflow => output('overflow');

  /// High for a valid transfer selecting an out-of-range pool.
  Logic get invalidPool => output('invalidPool');

  /// Creates a multi-pool buffered credit adapter.
  MultiPoolCreditToReadyValidAdapter(
      {required Logic clk,
      required Logic reset,
      required MultiPoolCreditInterface<LogicType> upstream,
      required List<ReadyValidInterface<LogicType>> downstreams,
      required this.depthPerPool,
      List<int>? poolDepths,
      String name = 'multi_pool_credit_to_ready_valid_adapter'})
      : poolCount = downstreams.length,
        poolDepths = List.unmodifiable(
            poolDepths ?? List.filled(downstreams.length, depthPerPool)),
        super(
            definitionName: 'MultiPoolCreditToReadyValidAdapter_N'
                '${downstreams.length}_D'
                '${poolDepths?.join('x') ?? depthPerPool}_'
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
    if (depthPerPool < 1) {
      throw ArgumentError.value(
          depthPerPool, 'depthPerPool', 'Must be at least one.');
    }
    if (this.poolDepths.length != poolCount ||
        this.poolDepths.any((depth) => depth < 1)) {
      throw ArgumentError.value(poolDepths, 'poolDepths',
          'Must provide one positive depth for each pool.');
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
    addOutput('debit', width: poolCount);
    addOutput('overflow', width: poolCount);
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

    final debitBits =
        List.generate(poolCount, (pool) => Logic(name: 'debit_$pool'));
    final overflowBits =
        List.generate(poolCount, (pool) => Logic(name: 'overflow_$pool'));
    final selectedPool = List.generate(
        poolCount,
        (pool) => this
            .upstream
            .pool
            .eq(Const(pool, width: max(1, poolCount.log2Ceil)))
            .named('${name}_selected_pool_$pool'));
    final poolIsValid =
        selectedPool.rconcat().or().named('${name}_pool_is_valid');
    final creditReturnBits =
        List.generate(poolCount, (pool) => Logic(name: 'credit_return_$pool'));

    for (var pool = 0; pool < poolCount; pool++) {
      final writeData = this.upstream.data.cloneTyped();
      final writeEnable = Logic(name: '${name}_write_enable_$pool');
      final readEnable = Logic(name: '${name}_read_enable_$pool');
      final fifo = Fifo<LogicType>(localClk, localReset,
          writeEnable: writeEnable,
          readEnable: readEnable,
          writeData: writeData,
          depth: this.poolDepths[pool],
          name: '${name}_fifo_$pool');
      final downstreamAccepted = (this.downstreams[pool].ready & ~fifo.empty)
          .named('${name}_downstream_accepted_$pool');
      writeData <= this.upstream.data;
      writeEnable <= this.upstream.valid & selectedPool[pool] & ~fifo.full;
      readEnable <= downstreamAccepted;
      this.downstreams[pool].valid <= ~fifo.empty;
      this.downstreams[pool].data <= fifo.readData;
      debitBits[pool] <= writeEnable;
      overflowBits[pool] <=
          this.upstream.valid & selectedPool[pool] & fifo.full;
      creditReturnBits[pool] <= downstreamAccepted;
    }

    debit <= debitBits.rconcat();
    overflow <= overflowBits.rconcat();
    invalidPool <= this.upstream.valid & ~poolIsValid;
    this.upstream.creditReturn <= creditReturnBits.rconcat();
  }
}
