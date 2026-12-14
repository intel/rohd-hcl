// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// shared_multi_queue_core_test.dart
// Tests shared-capacity queue actions on the core and its ready/valid shell.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

enum _Boundary { scheduledCore, retainedCore, readyValid }

class _QueueHarness extends Module {
  _QueueHarness(_Boundary boundary) {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final flush = addInput('flush', Logic());
    final enqueue = addInput('enqueue', Logic());
    final dequeue = addInput('dequeue', Logic());
    final dequeueQueue = addInput('dequeueQueue', Logic(width: 2), width: 2);
    final incoming = PoolRequest<Logic>(
      LogicStructure([
        Logic(name: 'value', width: 4),
        Logic(name: 'status', width: 4),
      ], name: 'word'),
      poolCount: 3,
    );
    incoming.data <= addInput('dataIn', Logic(width: 8), width: 8);
    incoming.pool <= addInput('queueIn', Logic(width: 2), width: 2);

    final Module queue;
    final Logic canEnqueue;
    final Logic canDequeue;
    final Logic responseValid;
    final PoolRequest<Logic> response;
    if (boundary == _Boundary.readyValid) {
      final upstream = ReadyAndValidInterface(incoming)..valid.gets(enqueue);
      final request = ReadyAndValidInterface<Logic>(Logic(width: 2))
        ..valid.gets(dequeue)
        ..data.gets(dequeueQueue);
      // The response boundary is a packed bridge of the stored schema.
      final downstream =
          ReadyAndValidInterface(PoolRequest(Logic(width: 8), poolCount: 3))
            ..ready.gets(addInput('consume', Logic()));
      queue = ReadyValidSharedMultiQueue(
        clk: clk,
        reset: reset,
        flush: flush,
        enqueue: upstream,
        dequeueRequest: request,
        dequeueResponse: downstream,
        queueCount: 3,
        capacity: 2,
      );
      canEnqueue = upstream.ready;
      canDequeue = request.ready;
      responseValid = downstream.valid;
      response = downstream.data;
    } else {
      final core = SharedMultiQueueCore(
        clk: clk,
        reset: reset,
        flush: flush,
        enqueue: enqueue,
        enqueueData: incoming,
        dequeue: dequeue,
        dequeueQueue: dequeueQueue,
        queueCount: 3,
        capacity: 2,
        consumeResponse: boundary == _Boundary.scheduledCore
            ? null
            : StaticOrRuntimeParameter.runtime(addInput('consume', Logic()),
                name: 'consumeResponse'),
      );
      queue = core;
      canEnqueue = core.canEnqueue;
      canDequeue = core.canDequeue;
      responseValid = core.responseValid;
      response = core.response;
    }

    addOutput('canEnqueue') <= canEnqueue;
    addOutput('canDequeue') <= canDequeue;
    addOutput('responseValid') <= responseValid;
    addOutput('dataOut', width: 8) <= response.data;
    addOutput('queueOut', width: 2) <= response.pool;
    for (final status in [
      'occupancy',
      'availableCount',
      'empty',
      'full',
      'nonEmptyQueues',
      'queueOccupancy0',
      'queueOccupancy1',
      'invalidEnqueueQueue',
      'invalidDequeueQueue',
      'dequeueEmpty',
      'capacityExhausted',
    ]) {
      final signal = queue.output(status);
      addOutput(status, width: signal.width) <= signal;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  final fourState = LogicValue.ofString('10xz0101');
  final retainedVectors = [
    Vector({
      'clk': 0,
      'reset': 1,
      'flush': 0,
      'enqueue': 0,
      'dataIn': 0,
      'queueIn': 3,
      'dequeue': 0,
      'dequeueQueue': 3,
      'consume': 0,
    }, {}),
    Vector({'clk': 1}, {'occupancy': 0, 'empty': 1, 'responseValid': 0}),
    // Out-of-range queue indices are reported and never taken.
    Vector({
      'clk': 0,
      'reset': 0,
      'enqueue': 1,
      'dequeue': 1
    }, {
      'canEnqueue': 0,
      'canDequeue': 0,
      'invalidEnqueueQueue': 1,
      'invalidDequeueQueue': 1,
    }),
    Vector({'clk': 1}, {'occupancy': 0, 'responseValid': 0}),
    // A same-edge enqueue cannot fund a dequeue of an empty queue.
    Vector({
      'clk': 0,
      'queueIn': 1,
      'dataIn': 0x31,
      'dequeueQueue': 1
    }, {
      'canEnqueue': 1,
      'canDequeue': 0,
      'dequeueEmpty': 1,
      'invalidEnqueueQueue': 0,
    }),
    Vector({
      'clk': 1
    }, {
      'occupancy': 1,
      'queueOccupancy1': 1,
      'nonEmptyQueues': 2,
      'responseValid': 0
    }),
    Vector({'clk': 0, 'dequeue': 0, 'queueIn': 0, 'dataIn': fourState},
        {'canEnqueue': 1}),
    Vector({'clk': 1},
        {'occupancy': 2, 'availableCount': 0, 'full': 1, 'queueOccupancy0': 1}),
    // An enqueue offered while the pool is full is ignored.
    Vector({'clk': 0, 'queueIn': 1, 'dataIn': 0x53},
        {'canEnqueue': 0, 'capacityExhausted': 1}),
    Vector({'clk': 1}, {'occupancy': 2, 'queueOccupancy1': 1}),
    // A dequeue funds that enqueue, here into its own one-entry queue.
    Vector({'clk': 0, 'dequeue': 1},
        {'canDequeue': 1, 'canEnqueue': 1, 'capacityExhausted': 0}),
    Vector({
      'clk': 1
    }, {
      'responseValid': 1,
      'dataOut': 0x31,
      'queueOut': 1,
      'occupancy': 2,
      'queueOccupancy1': 1
    }),
    // A held response blocks the next dequeue and keeps its payload.
    Vector({'clk': 0, 'enqueue': 0, 'dequeueQueue': 0},
        {'canDequeue': 0, 'dequeueEmpty': 0, 'responseValid': 1}),
    Vector({'clk': 1},
        {'responseValid': 1, 'dataOut': 0x31, 'queueOut': 1, 'occupancy': 2}),
    // Taking the response admits its replacement on the same edge.
    Vector({'clk': 0, 'consume': 1}, {'canDequeue': 1}),
    Vector({
      'clk': 1
    }, {
      'responseValid': 1,
      'dataOut': fourState,
      'queueOut': 0,
      'occupancy': 1,
      'queueOccupancy0': 0
    }),
    Vector({'clk': 0, 'dequeueQueue': 1}, {'canDequeue': 1}),
    Vector({'clk': 1},
        {'responseValid': 1, 'dataOut': 0x53, 'queueOut': 1, 'empty': 1}),
    // Populate a queue while holding the response, so both new requests
    // would otherwise be ready when the response consumer resumes.
    Vector({'clk': 0, 'dequeue': 0, 'consume': 0, 'enqueue': 1}, {}),
    Vector({'clk': 1}, {'occupancy': 1, 'responseValid': 1}),
    Vector({
      'clk': 0,
      'dequeue': 1,
      'consume': 1,
      'flush': 1,
    }, {
      'canEnqueue': 0,
      'canDequeue': 0,
      'responseValid': 1,
      'dataOut': 0x53,
    }),
    Vector(
        {'clk': 1}, {'occupancy': 0, 'nonEmptyQueues': 0, 'responseValid': 0}),
    // A consume offered with no response is ignored.
    Vector({'clk': 0, 'flush': 0, 'enqueue': 0, 'consume': 1},
        {'responseValid': 0, 'canDequeue': 0}),
    Vector({'clk': 1}, {'occupancy': 0, 'responseValid': 0}),
  ];
  for (final boundary in [_Boundary.retainedCore, _Boundary.readyValid]) {
    test('queues share slots, hold a response, and flush: ${boundary.name}',
        () async {
      final dut = _QueueHarness(boundary);
      await dut.build();
      await SimCompare.checkFunctionalVector(dut, retainedVectors);
      checkIverilogVector(dut, retainedVectors);
    });
  }

  test('scheduled consumer takes each response without retention', () async {
    final dut = _QueueHarness(_Boundary.scheduledCore);
    await dut.build();
    final core = dut.subModules.whereType<SharedMultiQueueCore<Logic>>().single;
    expect(core.retainsResponse, isFalse);
    expect(core.tryInput('consumeResponse'), isNull);
    expect(dut.dumpSystemVerilog(), isNot(contains('ReadyValidRegister')));

    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'flush': 0,
        'enqueue': 0,
        'dataIn': 0x11,
        'queueIn': 0,
        'dequeue': 0,
        'dequeueQueue': 0,
      }, {}),
      Vector({'clk': 1}, {'responseValid': 0}),
      Vector({'clk': 0, 'reset': 0, 'enqueue': 1}, {'canEnqueue': 1}),
      Vector({'clk': 1}, {'occupancy': 1}),
      Vector({'clk': 0, 'dataIn': 0x12}, {'canEnqueue': 1}),
      Vector({'clk': 1}, {'occupancy': 2, 'queueOccupancy0': 2}),
      Vector({'clk': 0, 'enqueue': 0, 'dequeue': 1},
          {'canDequeue': 1, 'responseValid': 0}),
      Vector({'clk': 1},
          {'responseValid': 1, 'dataOut': 0x11, 'queueOut': 0, 'occupancy': 1}),
      // A presented response does not block the next dequeue.
      Vector({'clk': 0}, {'canDequeue': 1, 'responseValid': 1}),
      Vector({'clk': 1}, {'responseValid': 1, 'dataOut': 0x12, 'occupancy': 0}),
      Vector({'clk': 0}, {'canDequeue': 0, 'dequeueEmpty': 1}),
      Vector({'clk': 1}, {'responseValid': 0}),
      Vector({'clk': 0, 'enqueue': 1, 'dequeue': 0}, {}),
      Vector({'clk': 1}, {'occupancy': 1}),
      Vector({'clk': 0, 'flush': 1, 'dequeue': 1},
          {'canEnqueue': 0, 'canDequeue': 0}),
      Vector({'clk': 1}, {'occupancy': 0, 'responseValid': 0}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    checkIverilogVector(dut, vectors);
  });

  test('core rejects configurations it cannot build', () {
    SharedMultiQueueCore<Logic> build(
            {int queueWidth = 2,
            int capacity = 2,
            StaticOrRuntimeParameter? consumeResponse}) =>
        SharedMultiQueueCore(
          clk: Logic(),
          reset: Logic(),
          enqueue: Logic(),
          enqueueData: PoolRequest(Logic(width: 8), poolCount: 3),
          dequeue: Logic(),
          dequeueQueue: Logic(width: queueWidth),
          queueCount: 3,
          capacity: capacity,
          consumeResponse: consumeResponse,
        );
    expect(build, returnsNormally);
    expect(() => build(queueWidth: 1), throwsArgumentError);
    expect(() => build(capacity: 0), throwsArgumentError);
    expect(
        () => build(
            consumeResponse: StaticOrRuntimeParameter.staticValue(
                value: false, name: 'consumeResponse')),
        throwsArgumentError);
  });
}
