// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_async_fifo_bridge.dart
// Dual-clock credit channel bridge with lossless returned-credit events.
//
// 2026 July 31
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Crosses a credit-controlled channel between independent clock domains.
///
/// Payloads cross from `writeClk` to `readClk`. Each accepted downstream item
/// enqueues one return event in the opposite direction; downstream acceptance
/// is held off when that return-event FIFO is full, so a credit cannot be lost
/// merely because the write domain is slower. The returned-credit pulse is in
/// the write domain and may be delayed by synchronizer latency.
///
/// As with [AsyncFifo], either reset flushes in-flight state in its domain.
/// A reset sequence must therefore externally re-provision credits before
/// resuming source traffic.
///
/// This one-pool API specializes [MultiPoolCreditAsyncFifoBridge], so scalar
/// and independent-pool links share the same bidirectional FIFO mechanism.
/// {@category Flow Control}
class CreditAsyncFifoBridge<LogicType extends Logic> extends Module {
  /// Payload entries crossing from the write to read clock domain.
  final int depth;

  /// Returned-credit events buffered from the read to write clock domain.
  final int returnDepth;

  /// Credit-controlled input in the write clock domain.
  late final CreditInterface<LogicType> upstream;

  /// Irrevocable output in the read clock domain.
  late final IrrevocableReadyValidInterface<LogicType> downstream;

  /// High when upstream traffic arrives while the forward FIFO is full.
  Logic get overflow => output('overflow');

  /// Creates a two-clock credit bridge.
  CreditAsyncFifoBridge(
      {required Logic writeClk,
      required Logic readClk,
      required Logic writeReset,
      required Logic readReset,
      required CreditInterface<LogicType> upstream,
      required ReadyValidInterface<LogicType> downstream,
      required this.depth,
      int? returnDepth,
      int syncStages = 2,
      String name = 'credit_async_fifo_bridge'})
      : returnDepth = returnDepth ?? depth,
        super(
            definitionName: 'CreditAsyncFifoBridge_D${depth}_R'
                '${returnDepth ?? depth}_'
                'S${syncStages}_W${upstream.data.width}_'
                '${payloadShapesIdentity([upstream.data, downstream.data])}',
            name: name) {
    if (!rohdPayloadsCompatible([upstream.data, downstream.data],
        ignoreConstantNames: true)) {
      throw ArgumentError('CDC bridge payload shapes must be compatible.');
    }
    final localWriteClk = addInput('writeClk', writeClk);
    final localReadClk = addInput('readClk', readClk);
    final localWriteReset = addInput('writeReset', writeReset);
    final localReadReset = addInput('readReset', readReset);
    addOutput('overflow');
    this.upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<LogicType>(downstream.data.cloneTyped()),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final multiPoolLink = MultiPoolCreditInterface<LogicType>(
      this.upstream.data.cloneTyped(),
      poolCount: 1,
    );
    multiPoolLink.data <= this.upstream.data;
    multiPoolLink.pool <= Const(0);
    multiPoolLink.valid <= this.upstream.valid;

    final implementation = MultiPoolCreditAsyncFifoBridge<LogicType>(
      writeClk: localWriteClk,
      readClk: localReadClk,
      writeReset: localWriteReset,
      readReset: localReadReset,
      upstream: multiPoolLink,
      downstreams: [this.downstream],
      depthPerPool: depth,
      returnDepth: this.returnDepth,
      syncStages: syncStages,
      name: '${name}_independent_pool',
    );
    this.upstream.creditReturn <= multiPoolLink.creditReturn[0];
    overflow <= implementation.overflow;
  }
}
