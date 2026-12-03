// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// core_protocol_shells_test.dart
// One protocol-neutral core attached to ready/valid and to credit boundaries.
//
// 2026 December 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

const _depth = 3;

/// A credit shell around the same [StorageQueue] core that
/// [ReadyValidStorageQueue] attaches to ready/valid boundaries.
class _CreditStorageQueue extends Module {
  late final CreditInterface<Logic> upstream;
  late final CreditInterface<Logic> downstream;

  Logic get overflow => output('overflow');

  _CreditStorageQueue({
    required Logic clk,
    required Logic reset,
    required CreditInterface<Logic> upstream,
    required CreditInterface<Logic> downstream,
  }) : super(definitionName: 'CreditStorageQueue', name: 'credit_queue') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');

    final enqueue = Logic(name: 'enqueue');
    final dequeue = Logic(name: 'dequeue');
    final payload = this.upstream.data.cloneTyped(name: 'enqueue_data');
    final core = StorageQueue<Logic>(
      clk: clk,
      reset: reset,
      enqueue: enqueue,
      enqueueData: payload,
      dequeue: dequeue,
      storageDepth: _depth,
      outputBufferDepth: 0,
    );
    CreditIngressAttachmentPolicy<Logic>(capacity: core.capacity).attach(
      upstream: this.upstream,
      canAccept: core.canEnqueue,
      slotReleased: dequeue,
      accept: enqueue,
      payload: payload,
      overflow: addOutput('overflow'),
      name: name,
    );
    CreditEgressAttachmentPolicy<Logic>(
      contract: this.downstream.contract.resolve(context: name),
    ).attach(
      clk: clk,
      reset: reset,
      downstream: this.downstream,
      offerValid: core.headValid,
      payload: core.head,
      emit: dequeue,
      name: name,
    );
  }
}

void main() {
  tearDown(Simulator.reset);

  test('one StorageQueue core serves ready/valid and credit boundaries',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();

    final readyValidIn = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final readyValidOut = ReadyAndValidInterface<Logic>(Logic(width: 8));
    final readyValid = ReadyValidStorageQueue<Logic>(
      clk: clk,
      reset: reset,
      upstream: readyValidIn,
      downstream: readyValidOut,
      storageDepth: _depth,
      outputBufferDepth: 0,
    );

    const contract =
        CreditContract(initialCredits: _depth, maximumCredits: _depth);
    final creditIn =
        CreditInterface<Logic>(Logic(width: 8), contract: contract);
    final creditOut =
        CreditInterface<Logic>(Logic(width: 8), contract: contract);
    final credit = _CreditStorageQueue(
      clk: clk,
      reset: reset,
      upstream: creditIn,
      downstream: creditOut,
    );

    await readyValid.build();
    await credit.build();
    expect(
      readyValid.subModules
          .whereType<StorageQueue<Logic>>()
          .single
          .definitionName,
      credit.subModules.whereType<StorageQueue<Logic>>().single.definitionName,
    );

    unawaited(Simulator.run());
    reset.inject(1);
    readyValidIn.valid.inject(0);
    readyValidOut.ready.inject(0);
    creditIn.valid.inject(0);
    creditOut.creditReturn.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    reset.inject(0);

    // The ready/valid producer waits for ready; the credited producer spends
    // one of its provisioned credits per item and never waits.
    const items = [0x11, 0x22, 0x33, 0x44, 0x55, 0x66];
    var readyValidSent = 0;
    var creditSent = 0;
    var senderCredits = _depth;
    final readyValidReceived = <int>[];
    final creditReceived = <int>[];
    var receiverOwes = 0;

    for (var cycle = 0; cycle < 60; cycle++) {
      final consume = cycle.isOdd;
      readyValidIn.valid.inject(readyValidSent < items.length ? 1 : 0);
      readyValidIn.data.inject(items[readyValidSent % items.length]);
      readyValidOut.ready.inject(consume ? 1 : 0);

      final sendCredit = creditSent < items.length && senderCredits > 0;
      creditIn.valid.inject(sendCredit ? 1 : 0);
      creditIn.data.inject(items[creditSent % items.length]);
      // The credited consumer returns one credit for each item it has taken.
      final returnCredit = consume && receiverOwes > 0;
      creditOut.creditReturn.inject(returnCredit ? 1 : 0);

      await clk.nextPosedge;
      if (readyValidIn.valid.previousValue!.toBool() &&
          readyValidIn.ready.previousValue!.toBool()) {
        readyValidSent++;
      }
      if (readyValidOut.valid.previousValue!.toBool() &&
          readyValidOut.ready.previousValue!.toBool()) {
        readyValidReceived.add(readyValidOut.data.previousValue!.toInt());
      }
      expect(credit.overflow.previousValue, LogicValue.zero);
      if (sendCredit) {
        creditSent++;
        senderCredits--;
      }
      if (creditIn.creditReturn.previousValue!.toBool()) {
        senderCredits++;
      }
      if (returnCredit) {
        receiverOwes--;
      }
      if (creditOut.valid.previousValue!.toBool()) {
        creditReceived.add(creditOut.data.previousValue!.toInt());
        receiverOwes++;
      }
      await clk.nextNegedge;
    }

    expect(readyValidReceived, items);
    expect(creditReceived, items);
    expect(senderCredits, _depth);
    await Simulator.endSimulation();
  });
}
