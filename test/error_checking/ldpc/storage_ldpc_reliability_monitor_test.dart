// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// storage_ldpc_reliability_monitor_test.dart
// Tests for storage LDPC reliability telemetry.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/ldpc/storage_ldpc_reliability_monitor.dart';
import 'package:rohd_hcl/src/error_control/ldpc/storage_ldpc_retry_controller.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
// Required when the supported ROHD release lacks module convenience APIs.
// ignore: unused_import
import 'package:rohd_hcl/src/rohd_compatibility.dart';
import 'package:test/test.dart';

void main() {
  setUp(() async {
    await Simulator.reset();
  });

  tearDown(() async {
    await Simulator.reset();
  });

  test('passes results through backpressure without counting early', () async {
    final fixture = _TelemetryFixture();
    await fixture.buildAndReset();
    fixture.downstream.ready.inject(0);
    fixture.drive(
      retry: 2,
      iterations: 5,
      retried: true,
      corrected: true,
    );
    await fixture.clk.nextPosedge;

    expect(fixture.downstream.valid.value, LogicValue.one);
    expect(fixture.upstream.ready.value, LogicValue.zero);
    expect(fixture.monitor.completedBlocks.value.toInt(), 0);

    fixture.downstream.ready.inject(1);
    await fixture.clk.nextNegedge;
    expect(fixture.monitor.refreshRecommended.value, LogicValue.one);
    await fixture.clk.nextPosedge;
    fixture.upstream.valid.inject(0);
    await fixture.clk.nextNegedge;

    expect(fixture.monitor.completedBlocks.value.toInt(), 1);
    expect(fixture.monitor.correctedBlocks.value.toInt(), 1);
    expect(fixture.monitor.retriedBlocks.value.toInt(), 1);
    expect(fixture.monitor.totalRetries.value.toInt(), 2);
    expect(fixture.monitor.totalIterations.value.toInt(), 5);
    expect(fixture.monitor.maximumRetryLevel.value.toInt(), 2);
    expect(fixture.monitor.maximumIterations.value.toInt(), 5);
    await Simulator.endSimulation();
  });

  test('classifies maintenance recommendations and saturating metrics',
      () async {
    final fixture = _TelemetryFixture(counterWidth: 3);
    await fixture.buildAndReset();

    await fixture.send(retry: 0, iterations: 1);
    expect(fixture.lastRefresh, isFalse);
    expect(fixture.lastRelocation, isFalse);

    await fixture.send(
      retry: 2,
      iterations: 4,
      retried: true,
      corrected: true,
    );
    expect(fixture.lastRefresh, isTrue);
    expect(fixture.lastRelocation, isFalse);

    await fixture.send(
      retry: 3,
      iterations: 0,
      retried: true,
      uncorrectable: true,
      mediaFailure: true,
    );
    expect(fixture.lastRefresh, isFalse);
    expect(fixture.lastRelocation, isTrue);

    await fixture.send(
      retry: 1,
      iterations: 7,
      retried: true,
      uncorrectable: true,
    );
    expect(fixture.lastRefresh, isFalse);
    expect(fixture.lastRelocation, isTrue);

    expect(fixture.monitor.completedBlocks.value.toInt(), 4);
    expect(fixture.monitor.correctedBlocks.value.toInt(), 1);
    expect(fixture.monitor.retriedBlocks.value.toInt(), 3);
    expect(fixture.monitor.uncorrectableBlocks.value.toInt(), 2);
    expect(fixture.monitor.mediaFailures.value.toInt(), 1);
    expect(fixture.monitor.totalRetries.value.toInt(), 6);
    expect(fixture.monitor.totalIterations.value.toInt(), 7);
    expect(fixture.monitor.maximumRetryLevel.value.toInt(), 3);
    expect(fixture.monitor.maximumIterations.value.toInt(), 7);
    await Simulator.endSimulation();
  });

  test('clear resets counters and maxima together', () async {
    final fixture = _TelemetryFixture();
    await fixture.buildAndReset();
    await fixture.send(
      retry: 2,
      iterations: 5,
      retried: true,
      corrected: true,
    );

    fixture.clear.inject(1);
    await fixture.clk.nextPosedge;
    fixture.clear.inject(0);
    await fixture.clk.nextNegedge;

    for (final counter in [
      fixture.monitor.completedBlocks,
      fixture.monitor.correctedBlocks,
      fixture.monitor.retriedBlocks,
      fixture.monitor.uncorrectableBlocks,
      fixture.monitor.mediaFailures,
      fixture.monitor.totalRetries,
      fixture.monitor.totalIterations,
      fixture.monitor.maximumRetryLevel,
      fixture.monitor.maximumIterations,
    ]) {
      expect(counter.value.toInt(), 0);
    }
    await Simulator.endSimulation();
  });

  test('generates telemetry accumulators and maintenance outputs', () async {
    final fixture = _TelemetryFixture();
    await fixture.monitor.build();

    final systemVerilog = fixture.monitor.dumpSystemVerilog();
    expect(
      systemVerilog,
      contains('module StorageLdpcReliabilityMonitor_'),
    );
    expect(systemVerilog, contains('module Accumulator_'));
    expect(systemVerilog, contains('refreshRecommended'));
  });
}

class _TelemetryFixture {
  final int counterWidth;
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic();
  final Logic clear = Logic();
  late final ReadyValidInterface<StorageLdpcDecodeResult> upstream;
  late final ReadyValidInterface<StorageLdpcDecodeResult> downstream;
  late final StorageLdpcReliabilityMonitor monitor;
  bool lastRefresh = false;
  bool lastRelocation = false;

  _TelemetryFixture({this.counterWidth = 8}) {
    upstream = ReadyValidInterface(_result('telemetry_input'));
    downstream = ReadyValidInterface(_result('telemetry_output'));
    monitor = StorageLdpcReliabilityMonitor(
      clk: clk,
      reset: reset,
      clear: clear,
      upstream: upstream,
      downstream: downstream,
      counterWidth: counterWidth,
      refreshRetryThreshold: 2,
      refreshIterationThreshold: 4,
    );
  }

  Future<void> buildAndReset() async {
    await monitor.build();
    unawaited(Simulator.run());
    reset.inject(1);
    clear.inject(0);
    upstream.valid.inject(0);
    upstream.data.inject(0);
    downstream.ready.inject(1);
    await clk.nextPosedge;
    reset.inject(0);
  }

  void drive({
    required int retry,
    required int iterations,
    bool retried = false,
    bool corrected = false,
    bool uncorrectable = false,
    bool mediaFailure = false,
  }) {
    upstream.data.requestId.inject(1);
    upstream.data.blockAddress.inject(2);
    upstream.data.message.inject(3);
    upstream.data.codeword.inject(4);
    upstream.data.syndrome.inject(0);
    upstream.data.retryLevelUsed.inject(retry);
    upstream.data.iterationsUsed.inject(iterations);
    upstream.data.retried.inject(retried ? 1 : 0);
    upstream.data.corrected.inject(corrected ? 1 : 0);
    upstream.data.uncorrectable.inject(uncorrectable ? 1 : 0);
    upstream.data.mediaFailure.inject(mediaFailure ? 1 : 0);
    upstream.valid.inject(1);
  }

  Future<void> send({
    required int retry,
    required int iterations,
    bool retried = false,
    bool corrected = false,
    bool uncorrectable = false,
    bool mediaFailure = false,
  }) async {
    drive(
      retry: retry,
      iterations: iterations,
      retried: retried,
      corrected: corrected,
      uncorrectable: uncorrectable,
      mediaFailure: mediaFailure,
    );
    await clk.nextNegedge;
    lastRefresh = monitor.refreshRecommended.value == LogicValue.one;
    lastRelocation = monitor.relocationRecommended.value == LogicValue.one;
    await clk.nextPosedge;
    upstream.valid.inject(0);
  }

  static StorageLdpcDecodeResult _result(String name) =>
      StorageLdpcDecodeResult(
        requestIdWidth: 3,
        blockAddressWidth: 8,
        messageWidth: 6,
        codewordWidth: 12,
        syndromeWidth: 6,
        retryLevelWidth: 2,
        iterationWidth: 3,
        name: name,
      );
}
