// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_in_order_write_coalescing_buffer.dart
// Ready/valid boundary for an in-order write coalescer.
//
// 2026 October 30
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Ready/valid shell for [InOrderWriteCoalescingBuffer].
///
/// [drainEnable] permits the next head to be presented. Once [downstream]
/// offers a head, the offer is held until accepted, reset, or flush.
/// The shell adds no storage or latency to the core.
/// {@category Memory}
class ReadyValidInOrderWriteCoalescingBuffer extends Module
    implements ReadyValidStorageStatus {
  @override
  final int capacity;

  /// Width of one buffered write address.
  int get addrWidth => upstream.data.addrWidth;

  /// Width of one buffered write address.
  int get addressWidth => addrWidth;

  /// Width of one buffered write data word.
  int get dataWidth => upstream.data.dataWidth;

  /// Byte lanes in one buffered write.
  int get byteCount => upstream.data.byteEnable.width;

  /// Incoming writes.
  late final ReadyValidInterface<ByteMaskedWriteRequest> upstream;

  /// Oldest drainable coalesced write.
  late final IrrevocableReadyValidInterface<ByteMaskedWriteRequest> downstream;

  /// Allows presentation of a new head on [downstream], not withdrawal.
  Logic get drainEnable => input('drainEnable');

  @override
  Logic get occupancy => output('occupancy');

  @override
  Logic get empty => output('empty');

  @override
  Logic get full => output('full');

  /// High when an accepted request updated an existing retained entry.
  Logic get coalescedWrite => output('coalescedWrite');

  /// High when an accepted request allocated a new tail entry.
  Logic get allocatedWrite => output('allocatedWrite');

  /// One bit per retained entry with an address equal to the incoming request.
  Logic get addressMatchMask => output('addressMatchMask');

  /// High when a matching oldest entry is already exposed and cannot change.
  Logic get coalesceBlockedByHead => output('coalesceBlockedByHead');

  /// Creates an in-order byte-masked write coalescing buffer.
  ReadyValidInOrderWriteCoalescingBuffer({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<ByteMaskedWriteRequest> upstream,
    required ReadyValidInterface<ByteMaskedWriteRequest> downstream,
    required Logic drainEnable,
    required this.capacity,
    Logic? flush,
    super.name = 'ready_valid_in_order_write_coalescing_buffer',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'ReadyValidInOrderWriteCoalescingBuffer_'
            'C${capacity}_A${upstream.data.addrWidth}_'
            'D${upstream.data.dataWidth}_'
            '${flush == null ? 'NoFlush' : 'Flush'}_',
            [upstream.data, downstream.data],
          ),
        ) {
    if (capacity < 1) {
      throw ArgumentError.value(capacity, 'capacity', 'Must be positive.');
    }
    if (!rohdPayloadsCompatible([
      upstream.data,
      downstream.data,
    ], allowRenamedClones: true)) {
      throw ArgumentError('Input and output write schemas must match.');
    }
    upstream.requireProviderComposableWith(
      ReadyValidContract.readyAndValid,
      consumerName: name,
    );
    downstream.requireConsumerComposableWith(
      ReadyValidContract.irrevocable,
      providerName: name,
    );

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localFlush = flush == null ? null : addInput('flush', flush);
    final localDrainEnable = addInput('drainEnable', drainEnable);
    this.upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<ByteMaskedWriteRequest>(
        cloneTypedPayload(downstream.data),
      ),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final enqueue = Logic(name: 'enqueue');
    final enqueueData = cloneTypedPayload(this.upstream.data);
    final dequeue = Logic(name: 'dequeue');
    final egress = ReadyValidEgressAttachmentPolicy<ByteMaskedWriteRequest>(
      coreGatesTransfer: true,
    );
    final core = InOrderWriteCoalescingBuffer(
      clk: localClk,
      reset: localReset,
      enqueue: enqueue,
      enqueueData: enqueueData,
      drainEnable: localDrainEnable,
      consumeHead: egress.transferControl(dequeue, name: 'consumeHead'),
      capacity: capacity,
      flush: localFlush,
      name: 'coalescer',
    );
    ReadyValidIngressAttachmentPolicy<ByteMaskedWriteRequest>(
      supportsSameCycleReplacement: true,
      coreGatesAccept: true,
    ).attach(
      upstream: this.upstream,
      canAccept: core.canEnqueue,
      accept: enqueue,
      payload: enqueueData,
    );
    egress.attach(
      downstream: this.downstream,
      offerValid: core.headValid,
      payload: core.head,
      transfer: dequeue,
    );

    addOutput('occupancy', width: core.occupancy.width) <= core.occupancy;
    addOutput('empty') <= core.empty;
    addOutput('full') <= core.full;
    addOutput('coalescedWrite') <= core.coalescedWrite;
    addOutput('allocatedWrite') <= core.allocatedWrite;
    addOutput('addressMatchMask', width: capacity) <= core.addressMatchMask;
    addOutput('coalesceBlockedByHead') <= core.coalesceBlockedByHead;
  }
}
