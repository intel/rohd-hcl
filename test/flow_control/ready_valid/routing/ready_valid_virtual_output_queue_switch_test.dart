// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_virtual_output_queue_switch_test.dart
// Tests shared-capacity virtual output queue switching.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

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
