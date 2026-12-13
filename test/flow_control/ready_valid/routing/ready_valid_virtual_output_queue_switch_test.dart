// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_virtual_output_queue_switch_test.dart
// Tests shared-capacity virtual output queue switching.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Domain extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;

  _Domain(this.payloadShapeMetadata, {super.name}) : super(width: 8);

  @override
  _Domain clone({String? name}) =>
      _Domain(payloadShapeMetadata, name: name ?? this.name);
}

void main() {
  tearDown(Simulator.reset);

  test('validates all input and output schemas across packed bridges', () {
    ReadyValidVirtualOutputQueueSwitch<Logic> build(
            Logic input, List<Logic> outputs) =>
        ReadyValidVirtualOutputQueueSwitch<Logic>(
          clk: Logic(),
          reset: Logic(),
          upstreams: [
            ReadyAndValidInterface<PoolRequest<Logic>>(
              PoolRequest<Logic>(input, poolCount: 2),
            ),
          ],
          downstreams: [
            for (final payload in outputs)
              ReadyAndValidInterface<Logic>(payload),
          ],
          inputCapacity: 2,
        );

    expect(
      () => build(Logic(width: 8), [_Domain('a'), _Domain('b')]),
      throwsArgumentError,
    );
    expect(
      () => build(Logic(width: 8), [_Domain('a'), _Domain('a')]),
      returnsNormally,
    );
  });

  test('action core validates schemas across packed inputs', () {
    VirtualOutputQueueSwitch<Logic> build(List<Logic> outputs) =>
        VirtualOutputQueueSwitch<Logic>(
          clk: Logic(),
          reset: Logic(),
          enqueue: [Logic()],
          enqueueData: [PoolRequest<Logic>(Logic(width: 8), poolCount: 2)],
          outputServices: [Logic(), Logic()],
          outputPayloads: outputs,
          inputCapacity: 1,
        );
    expect(() => build([_Domain('a'), _Domain('b')]), throwsArgumentError);
    expect(() => build([_Domain('a'), _Domain('a')]), returnsNormally);
  });

  test('legacy storage receives each ingress protocol contract', () {
    final contracts = <ReadyValidContract>[];
    final defaultStorage = readyValidCachedHeadSharedMultiQueueFunctor<Logic>();
    final custom = ParallelHeadSharedMultiQueueFunctor<Logic>(
      'inspectIngressContract',
      ({
        required clk,
        required reset,
        required flush,
        required enqueue,
        required dequeueRequest,
        required queueCount,
        required capacity,
        required name,
      }) {
        contracts.add(enqueue.contract);
        return defaultStorage(
          clk: clk,
          reset: reset,
          flush: flush,
          enqueue: enqueue,
          dequeueRequest: dequeueRequest,
          queueCount: queueCount,
          capacity: capacity,
          name: name,
        );
      },
    );
    ReadyValidVirtualOutputQueueSwitch<Logic>(
      clk: Logic(),
      reset: Logic(),
      upstreams: [
        ReadyAndValidInterface(PoolRequest(Logic(width: 8), poolCount: 1)),
        ReadyThenValidInterface(PoolRequest(Logic(width: 8), poolCount: 1)),
      ],
      downstreams: [ReadyValidInterface(Logic(width: 8))],
      inputCapacity: 2,
      storageImplementation: custom,
    );
    expect(contracts,
        [ReadyValidContract.readyAndValid, ReadyValidContract.readyThenValid]);
  });

  test('independent VOQ heads avoid head-of-line blocking', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final flush = Logic();
    final outputEnable = Logic(width: 2);
    final upstreams = [
      for (var input = 0; input < 2; input++)
        ReadyAndValidInterface(
          PoolRequest(
            Logic(width: 8, name: 'input${input}Data'),
            poolCount: 2,
          ),
        ),
    ];
    final downstreams = [
      for (var output = 0; output < 2; output++)
        ReadyValidInterface(
          Logic(width: 8, name: 'output${output}Data'),
        ),
    ];
    final voqSwitch = ReadyValidVirtualOutputQueueSwitch(
      clk: clk,
      reset: reset,
      flush: flush,
      outputEnable: outputEnable,
      upstreams: upstreams,
      downstreams: downstreams,
      inputCapacity: 4,
      iterationCount: 2,
    );
    await voqSwitch.build();
    unawaited(Simulator.run());

    reset.inject(1);
    flush.inject(0);
    outputEnable.inject(0);
    for (final upstream in upstreams) {
      upstream
        ..valid.inject(0)
        ..data.data.inject(0)
        ..data.pool.inject(0);
    }
    for (final downstream in downstreams) {
      downstream.ready.inject(1);
    }
    await clk.nextPosedge;
    reset.inject(0);

    Future<void> enqueue(int input, int output, int payload) async {
      upstreams[input]
        ..valid.inject(1)
        ..data.pool.inject(output)
        ..data.data.inject(payload);
      await clk.nextPosedge;
      upstreams[input].valid.inject(0);
    }

    await enqueue(0, 0, 0xa0);
    await enqueue(0, 1, 0xa1);

    // Output 0 is not currently eligible. The second logical queue remains
    // independently visible and can service output 1.
    outputEnable.inject(2);
    await Simulator.tick();
    expect(voqSwitch.grant.value.toInt(), 2);
    expect(downstreams[0].valid.value, LogicValue.zero);
    expect(downstreams[1].valid.value, LogicValue.zero);
    await clk.nextPosedge;
    await Simulator.tick();
    expect(downstreams[1].valid.value, LogicValue.one);
    expect(downstreams[1].data.value.toInt(), 0xa1);

    outputEnable.inject(1);
    await Simulator.tick();
    expect(voqSwitch.grant.value.toInt(), 1);
    await clk.nextPosedge;
    await Simulator.tick();
    expect(downstreams[0].valid.value, LogicValue.one);
    expect(downstreams[0].data.value.toInt(), 0xa0);
    await clk.nextPosedge;
    await Simulator.tick();
    expect(voqSwitch.nonEmptyVoqs.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('preserves each VOQ under concurrent randomized traffic', () async {
    const inputCount = 2;
    const outputCount = 2;
    const transfersPerInput = 48;
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final outputEnable = Logic(width: outputCount);
    final upstreams = [
      for (var input = 0; input < inputCount; input++)
        ReadyAndValidInterface(
          PoolRequest(Logic(width: 8), poolCount: outputCount),
        ),
    ];
    final downstreams = [
      for (var output = 0; output < outputCount; output++)
        ReadyValidInterface(Logic(width: 8)),
    ];
    final dut = ReadyValidVirtualOutputQueueSwitch(
      clk: clk,
      reset: reset,
      outputEnable: outputEnable,
      upstreams: upstreams,
      downstreams: downstreams,
      inputCapacity: 4,
      iterationCount: 2,
    );
    await dut.build();
    unawaited(Simulator.run());
    reset.inject(1);
    outputEnable.inject(0);
    for (final upstream in upstreams) {
      upstream.valid.inject(0);
      upstream.data.pool.inject(0);
      upstream.data.data.inject(0);
    }
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    final expected = [
      for (var input = 0; input < inputCount; input++)
        [for (var output = 0; output < outputCount; output++) Queue<int>()],
    ];
    final sent = List.filled(inputCount, 0);
    final random = Random(737);
    var delivered = 0;
    var inputStalls = 0;
    var outputStalls = 0;
    var parallelMatches = 0;
    for (var cycle = 0;
        cycle < 1000 && delivered < inputCount * transfersPerInput;
        cycle++) {
      await clk.nextNegedge;
      final draining = sent.every((count) => count == transfersPerInput);
      outputEnable.inject(draining ? 3 : random.nextInt(4));
      for (var input = 0; input < inputCount; input++) {
        final sequence = sent[input];
        upstreams[input].valid.inject(sequence < transfersPerInput ? 1 : 0);
        upstreams[input].data.pool.inject((sequence + input) % outputCount);
        upstreams[input].data.data.inject((input << 7) | sequence);
      }
      for (final downstream in downstreams) {
        downstream.ready.inject(draining || random.nextBool() ? 1 : 0);
      }
      await Simulator.tick();
      expect(
        dut.invalidStorageCommit.value.toInt(),
        0,
        reason: 'Unaccepted match at cycle $cycle.',
      );
      final committed = dut.committed.value.toInt();
      if (committed == 6 || committed == 9) {
        parallelMatches++;
      }
      for (var input = 0; input < inputCount; input++) {
        if (upstreams[input].stalled.value == LogicValue.one) {
          inputStalls++;
        }
        if (upstreams[input].accepted.value == LogicValue.one) {
          final output = upstreams[input].data.pool.value.toInt();
          expected[input][output].addLast(
            upstreams[input].data.data.value.toInt(),
          );
          sent[input]++;
        }
      }
      for (var output = 0; output < outputCount; output++) {
        if (downstreams[output].stalled.value == LogicValue.one) {
          outputStalls++;
        }
        if (downstreams[output].accepted.value == LogicValue.one) {
          final data = downstreams[output].data.value.toInt();
          final input = data >> 7;
          expect(
            expected[input][output],
            isNotEmpty,
            reason: 'Unexpected output $output payload at cycle $cycle.',
          );
          expect(
            data,
            expected[input][output].removeFirst(),
            reason: 'VOQ $input/$output reordered at cycle $cycle.',
          );
          delivered++;
        }
      }
      await clk.nextPosedge;
    }
    expect(sent, [transfersPerInput, transfersPerInput]);
    expect(delivered, inputCount * transfersPerInput);
    expect(inputStalls, greaterThan(0));
    expect(outputStalls, greaterThan(0));
    expect(parallelMatches, greaterThan(0));
    expect(
      expected.expand((queues) => queues).every((queue) => queue.isEmpty),
      isTrue,
    );
    await Simulator.endSimulation();
  });

  test('two iterations serve distinct outputs concurrently', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstreams = [
      for (var input = 0; input < 2; input++)
        ReadyAndValidInterface(
          PoolRequest(
            Logic(width: 8, name: 'input${input}Data'),
            poolCount: 2,
          ),
        ),
    ];
    final downstreams = [
      for (var output = 0; output < 2; output++)
        ReadyValidInterface(
          Logic(width: 8, name: 'output${output}Data'),
        ),
    ];
    final voqSwitch = ReadyValidVirtualOutputQueueSwitch(
      clk: clk,
      reset: reset,
      upstreams: upstreams,
      downstreams: downstreams,
      inputCapacity: 2,
      iterationCount: 2,
    );
    await voqSwitch.build();
    unawaited(Simulator.run());

    reset.inject(1);
    for (final upstream in upstreams) {
      upstream
        ..valid.inject(0)
        ..data.data.inject(0)
        ..data.pool.inject(0);
    }
    downstreams[0].ready.inject(1);
    downstreams[1].ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstreams[0]
      ..valid.inject(1)
      ..data.pool.inject(1)
      ..data.data.inject(0xb1);
    upstreams[1]
      ..valid.inject(1)
      ..data.pool.inject(0)
      ..data.data.inject(0xc0);
    await clk.nextPosedge;
    for (final upstream in upstreams) {
      upstream.valid.inject(0);
    }

    await Simulator.tick();
    expect(voqSwitch.grant.value.toInt(), 6);
    expect(downstreams.map((port) => port.valid.value),
        [LogicValue.zero, LogicValue.zero]);
    expect(voqSwitch.committed.value.toInt(), 6);
    await clk.nextPosedge;
    await Simulator.tick();
    expect(voqSwitch.nonEmptyVoqs.value.toInt(), 0);
    expect(downstreams[0].data.value.toInt(), 0xc0);
    expect(downstreams[1].valid.value, LogicValue.one);
    expect(downstreams[1].data.value.toInt(), 0xb1);
    expect(voqSwitch.invalidStorageCommit.value.toInt(), 0);

    await clk.nextNegedge;
    await clk.nextPosedge;
    await Simulator.tick();
    expect(downstreams[0].valid.value, LogicValue.zero);
    expect(downstreams[1].valid.value, LogicValue.one);
    downstreams[1].ready.inject(1);
    await Simulator.tick();
    expect(voqSwitch.committed.value.toInt(), 0);
    await clk.nextPosedge;
    await Simulator.tick();
    expect(voqSwitch.nonEmptyVoqs.value.toInt(), 0);
    expect(downstreams[1].valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('action switch honors independent output services', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final flush = Logic();
    final enqueue = Logic();
    final data = PoolRequest(Logic(width: 8), poolCount: 2);
    final services = [Logic(), Logic()];
    final core = VirtualOutputQueueSwitch(
      clk: clk,
      reset: reset,
      flush: flush,
      enqueue: [enqueue],
      enqueueData: [data],
      outputServices: services,
      outputPayloads: [Logic(width: 8), Logic(width: 8)],
      inputCapacity: 2,
    );
    await core.build();
    unawaited(Simulator.run());
    reset.inject(1);
    flush.inject(0);
    enqueue.inject(0);
    data.pool.inject(0);
    data.data.inject(0);
    for (final service in services) {
      service.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);
    enqueue.inject(1);
    data.data.inject(0xa0);
    await clk.nextPosedge;
    data.pool.inject(1);
    data.data.inject(0xb1);
    await clk.nextPosedge;
    enqueue.inject(0);
    services[1].inject(1);
    await Simulator.tick();
    expect(core.outputSelected.value.toInt(), 2);
    expect(core.outputData[1].value.toInt(), 0xb1);
    expect(core.committed.value.toInt(), 2);
    expect(core.invalidStorageCommit.value.toInt(), 0);
    await clk.nextPosedge;
    services[1].inject(0);
    services[0].inject(1);
    await Simulator.tick();
    expect(core.outputSelected.value.toInt(), 1);
    expect(core.outputData[0].value.toInt(), 0xa0);
    flush.inject(1);
    await Simulator.tick();
    expect(core.outputSelected.value.toInt(), 0);
    await clk.nextPosedge;
    flush.inject(0);
    await Simulator.tick();
    expect(core.nonEmptyVoqs.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  for (final synchronous in [false, true]) {
    test('legacy ${synchronous ? 'synchronous' : 'custom register'} storage',
        () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final outputEnable = Logic();
      final upstream = ReadyAndValidInterface(
        PoolRequest(Logic(width: 8), poolCount: 1),
      );
      final downstream = ReadyValidInterface(Logic(width: 8));
      final implementation = synchronous
          ? readyValidSynchronousCachedHeadSharedMultiQueueFunctor<Logic>()
          : readyValidCachedHeadSharedMultiQueueFunctor<Logic>();
      var constructed = 0;
      final custom = ParallelHeadSharedMultiQueueFunctor<Logic>(
        'custom_${implementation.identity}',
        ({
          required clk,
          required reset,
          required flush,
          required enqueue,
          required dequeueRequest,
          required queueCount,
          required capacity,
          required name,
        }) {
          constructed++;
          return implementation(
            clk: clk,
            reset: reset,
            flush: flush,
            enqueue: enqueue,
            dequeueRequest: dequeueRequest,
            queueCount: queueCount,
            capacity: capacity,
            name: name,
          );
        },
      );
      final voqSwitch = ReadyValidVirtualOutputQueueSwitch(
        clk: clk,
        reset: reset,
        outputEnable: outputEnable,
        upstreams: [upstream],
        downstreams: [downstream],
        inputCapacity: 3,
        storageImplementation: custom,
      );
      expect(constructed, 1);
      await voqSwitch.build();
      unawaited(Simulator.run());
      reset.inject(1);
      outputEnable.inject(0);
      upstream.valid.inject(0);
      upstream.data.pool.inject(0);
      upstream.data.data.inject(0);
      downstream.ready.inject(1);
      await clk.nextPosedge;
      reset.inject(0);
      for (final value in [0x11, 0x22, 0x33]) {
        await clk.nextNegedge;
        upstream.valid.inject(1);
        upstream.data.data.inject(value);
        await Simulator.tick();
        expect(upstream.ready.value, LogicValue.one);
        await clk.nextPosedge;
      }
      upstream.valid.inject(0);
      outputEnable.inject(1);
      final received = <int>[];
      var sawRefill = false;
      for (var cycle = 0; cycle < 20 && received.length < 3; cycle++) {
        await clk.nextNegedge;
        await Simulator.tick();
        if (voqSwitch.nonEmptyVoqs.value.toInt() != 0 &&
            voqSwitch.availableVoqHeads.value.toInt() == 0) {
          sawRefill = true;
        }
        expect(voqSwitch.invalidStorageCommit.value.toInt(), 0);
        if (downstream.valid.value == LogicValue.one) {
          received.add(downstream.data.value.toInt());
        }
        await clk.nextPosedge;
      }
      expect(received, [0x11, 0x22, 0x33]);
      expect(sawRefill, synchronous);
      await Simulator.endSimulation();
    });
  }

  test('flush suppresses service and invalid destinations are diagnosed',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final flush = Logic();
    final outputEnable = Logic(width: 3);
    final upstream = ReadyAndValidInterface(
      PoolRequest(
        Logic(width: 8, name: 'inputData'),
        poolCount: 3,
      ),
    );
    final downstreams = [
      for (var output = 0; output < 3; output++)
        ReadyValidInterface(
          Logic(width: 8, name: 'output${output}Data'),
        ),
    ];
    final voqSwitch = ReadyValidVirtualOutputQueueSwitch(
      clk: clk,
      reset: reset,
      flush: flush,
      outputEnable: outputEnable,
      upstreams: [upstream],
      downstreams: downstreams,
      inputCapacity: 3,
    );
    await voqSwitch.build();
    unawaited(Simulator.run());

    reset.inject(1);
    flush.inject(0);
    outputEnable.inject(0);
    upstream
      ..valid.inject(0)
      ..data.data.inject(0)
      ..data.pool.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(1);
    }
    await clk.nextPosedge;
    reset.inject(0);

    upstream
      ..valid.inject(1)
      ..data.pool.inject(2)
      ..data.data.inject(0xd2);
    await clk.nextPosedge;
    upstream
      ..data.pool.inject(3)
      ..data.data.inject(0xff);
    await Simulator.tick();
    expect(voqSwitch.invalidDestination.value.toInt(), 1);

    upstream.valid.inject(0);
    outputEnable.inject(7);
    flush.inject(1);
    await Simulator.tick();
    expect(voqSwitch.grant.value.toInt(), 0);
    await clk.nextPosedge;
    flush.inject(0);
    await Simulator.tick();
    expect(voqSwitch.nonEmptyVoqs.value.toInt(), 0);
    await Simulator.endSimulation();
  });
}
