// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_async_fifo.dart
// A ready/valid clock-domain crossing bridge backed by an asynchronous FIFO.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A ready/valid clock-domain crossing bridge backed by an [AsyncFifo].
///
/// Upstream signals belong to the write clock domain and downstream signals
/// belong to the read clock domain. The bridge's upstream ready response is
/// capacity-derived in the write domain; its downstream offer is irrevocable
/// in the read domain. Reset both domains on their own clocks and allow the
/// pointer synchronizers to settle before resuming traffic.
///
/// [LogicType] may be a scalar [Logic] or a typed [LogicStructure].
/// {@category Memory}
class ReadyValidAsyncFifo<LogicType extends Logic> extends Module {
  /// Upstream interface in the write clock domain.
  late final ReadyValidInterface<LogicType> upstream;

  /// Downstream interface in the read clock domain.
  late final IrrevocableReadyValidInterface<LogicType> downstream;

  /// Underlying dual-clock FIFO.
  @protected
  late final AsyncFifo<LogicType> fifo;

  /// FIFO capacity, a power of two of at least two.
  final int depth;

  /// Number of pointer synchronization stages.
  final int syncStages;

  /// Write-domain clock.
  @protected
  late final Logic writeClk;

  /// Read-domain clock.
  @protected
  late final Logic readClk;

  /// Write-domain reset.
  @protected
  late final Logic writeReset;

  /// Read-domain reset.
  @protected
  late final Logic readReset;

  /// Creates a ready/valid async FIFO bridge.
  ///
  /// [memoryConfiguration] and [storageReadLatency] select the payload
  /// storage of the [AsyncFifo]: flops, or a synchronous memory read on
  /// [readClk] when the configuration names an SRAM, a read latency is
  /// given, or neither is given and the SRAM of the configuration in scope
  /// has a separate read clock. The handshakes are the same with either.
  ReadyValidAsyncFifo(
      {required Logic writeClk,
      required Logic readClk,
      required Logic writeReset,
      required Logic readReset,
      required ReadyValidInterface<LogicType> upstream,
      required ReadyValidInterface<LogicType> downstream,
      required this.depth,
      this.syncStages = 2,
      MemoryConfiguration? memoryConfiguration,
      int? storageReadLatency,
      super.name = 'ready_valid_async_fifo'})
      : super(
            definitionName: 'ReadyValidAsyncFifo_D${depth}_S${syncStages}_'
                'W${upstream.data.width}'
                '${memoryConfiguration == null && storageReadLatency == null //
                    ? '' //
                    : '_L${storageReadLatency ?? 'c'}_'
                        '${resolveMemoryConfiguration(memoryConfiguration) //
                            .implementationIdentity}'}') {
    downstream.validatePayloadCompatibility(upstream.data);
    this.writeClk = addInput('writeClk', writeClk);
    this.readClk = addInput('readClk', readClk);
    this.writeReset = addInput('writeReset', writeReset);
    this.readReset = addInput('readReset', readReset);

    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<LogicType>(
          cloneInterfacePayload(downstream.data)),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final writeEnable = Logic(name: 'write_enable');
    final readEnable = Logic(name: 'read_enable');
    fifo = AsyncFifo<LogicType>(
        writeClk: this.writeClk,
        readClk: this.readClk,
        writeReset: this.writeReset,
        readReset: this.readReset,
        writeEnable: writeEnable,
        writeData: this.upstream.data,
        readEnable: readEnable,
        depth: depth,
        syncStages: syncStages,
        memoryConfiguration: memoryConfiguration,
        storageReadLatency: storageReadLatency,
        name: 'fifo');

    writeEnable <= this.upstream.valid & ~fifo.full;
    this.upstream.ready <= ~fifo.full;
    readEnable <= this.downstream.ready & ~fifo.empty;
    this.downstream.valid <= ~fifo.empty;
    connectPackedPayload(this.downstream.data, fifo.readData.packed);
  }
}
