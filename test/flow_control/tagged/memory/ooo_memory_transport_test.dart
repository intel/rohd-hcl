// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ooo_memory_transport_test.dart
// Tests for protocol-neutral out-of-order memory transport.
//
// 2026 September 8
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Refill extends OutOfOrderMemoryRefillResponse
    implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;

  _Refill(this.payloadShapeMetadata, {super.name})
      : super(
          transactionTagWidth: 2,
          lineAddressWidth: 8,
          recoveryEpochWidth: 2,
          dataWidth: 16,
        );

  @override
  _Refill clone({String? name}) =>
      _Refill(payloadShapeMetadata, name: name ?? this.name);
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('transport payloads preserve operation, line, and epoch identity', () {
    final miss = OutOfOrderMemoryMissRequest(
      operationTagWidth: 4,
      lineAddressWidth: 12,
      recoveryEpochWidth: 2,
    );
    final replay = OutOfOrderMemoryReplayRequest(
      operationTagWidth: 4,
      missIndexWidth: 3,
      lineAddressWidth: 12,
      recoveryEpochWidth: 2,
      reasonWidth: 3,
    );
    final response = OutOfOrderMemoryRefillResponse(
      transactionTagWidth: 4,
      lineAddressWidth: 12,
      recoveryEpochWidth: 2,
      dataWidth: 64,
    );

    expect(miss.elements.length, 4);
    expect(replay.elements.length, 5);
    expect(response.elements.length, 4);
    expect(response.data.width, 64);
    expect(response.recoveryEpoch.width, 2);
  });

  // Every accepted replay must release its reference on the same transfer,
  // including after either consumer stalls for several cycles.
  test('replay acceptance is atomic with miss-reference release', () async {
    final input = ReadyAndValidInterface(OutOfOrderMemoryReplayRequest(
      operationTagWidth: 4,
      missIndexWidth: 2,
      lineAddressWidth: 8,
      recoveryEpochWidth: 2,
      reasonWidth: 2,
    ));
    final downstream = ReadyAndValidInterface(input.data.clone());
    final release = ReadyAndValidInterface(TagRelease(tagWidth: 2));
    final boundary = OutOfOrderMemoryReplayReferenceRelease(
      input: input,
      downstream: downstream,
      missRelease: release,
    );
    await boundary.build();
    Simulator.setMaxSimTime(100);
    unawaited(Simulator.run());

    input.data
      ..inject(0)
      ..operationTag.inject(9)
      ..missIndex.inject(2)
      ..lineAddress.inject(0xa5)
      ..recoveryEpoch.inject(3)
      ..reason.inject(1);
    var replayCount = 0;
    var releaseCount = 0;
    var acceptedCount = 0;
    final offers = [
      for (var cycle = 0; cycle < 3; cycle++) (1, 1, 0),
      for (var cycle = 0; cycle < 3; cycle++) (1, 0, 1),
      (1, 0, 0),
      (1, 1, 1),
      (0, 1, 1),
      (0, 0, 1),
      (0, 1, 0),
      (0, 0, 0),
    ];
    for (final (valid, replayReady, releaseReady) in offers) {
      input.valid.inject(valid);
      downstream.ready.inject(replayReady);
      release.ready.inject(releaseReady);
      await Simulator.tick();
      final accepted = LogicValue.ofInt(valid & replayReady & releaseReady, 1);
      expect(input.accepted.value, accepted);
      expect(downstream.accepted.value, accepted,
          reason: 'Replay must wait for reference release.');
      expect(release.accepted.value, accepted,
          reason: 'Reference release must wait for replay.');
      expect(downstream.data.value, input.data.value);
      expect(release.data.tag.value, input.data.missIndex.value);
      acceptedCount += input.accepted.value.toInt();
      replayCount += downstream.accepted.value.toInt();
      releaseCount += release.accepted.value.toInt();
    }
    expect(acceptedCount, 1);
    expect(replayCount, acceptedCount);
    expect(releaseCount, acceptedCount);

    await Simulator.endSimulation();
  });

  test('atomic replay rejects ready signals that may depend on valid', () {
    for (final releaseWaitsForValid in [false, true]) {
      final input = ReadyAndValidInterface(OutOfOrderMemoryReplayRequest(
        operationTagWidth: 4,
        missIndexWidth: 2,
        lineAddressWidth: 8,
        recoveryEpochWidth: 2,
        reasonWidth: 2,
      ));
      final downstream = ReadyValidInterface(input.data.clone(),
          contract: releaseWaitsForValid
              ? ReadyValidContract.readyAndValid
              : ReadyValidContract.validThenReady);
      final release = ReadyValidInterface(TagRelease(tagWidth: 2),
          contract: releaseWaitsForValid
              ? ReadyValidContract.validThenReady
              : ReadyValidContract.readyAndValid);
      expect(
          () => OutOfOrderMemoryReplayReferenceRelease(
              input: input, downstream: downstream, missRelease: release),
          throwsArgumentError);
    }
  });

  test('recovery epoch guard cannot reinterpret a refill payload', () {
    expect(
        () => OutOfOrderMemoryRecoveryEpochGuard(
              currentEpoch: Logic(width: 2),
              input: ReadyAndValidInterface(_Refill('line')),
              output: ReadyAndValidInterface(_Refill('different')),
            ),
        throwsA(isA<PortTypeException>()));
  });

  test('recovery epoch guard consumes stale responses without blocking',
      () async {
    final epoch = Logic(width: 2);
    final input = ReadyValidInterface(OutOfOrderMemoryRefillResponse(
      transactionTagWidth: 2,
      lineAddressWidth: 8,
      recoveryEpochWidth: 2,
      dataWidth: 16,
    ));
    final output = ReadyValidInterface(input.data.clone());
    final guard = OutOfOrderMemoryRecoveryEpochGuard(
      currentEpoch: epoch,
      input: input,
      output: output,
    );
    await guard.build();
    Simulator.setMaxSimTime(100);
    unawaited(Simulator.run());

    epoch.inject(1);
    input.valid.inject(1);
    input.data
      ..inject(0)
      ..recoveryEpoch.inject(0);
    output.ready.inject(0);
    await Simulator.tick();
    expect(output.valid.value, LogicValue.zero);
    expect(input.ready.value, LogicValue.one);
    expect(guard.staleResponse.value, LogicValue.one);

    input.data.recoveryEpoch.inject(1);
    await Simulator.tick();
    expect(output.valid.value, LogicValue.one);
    expect(input.ready.value, LogicValue.zero);
    expect(guard.staleResponse.value, LogicValue.zero);
    output.ready.inject(1);
    await Simulator.tick();
    expect(output.accepted.value, LogicValue.one);
    expect(input.accepted.value, LogicValue.one);

    await Simulator.endSimulation();
  });
}
