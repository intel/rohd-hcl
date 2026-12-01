// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// valid_only_delay_test.dart
// Tests for Valid Only Delay.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('delays data and bubbles by the configured latency', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ValidOnlyInterface(Logic(width: 8));
    final downstream = ValidOnlyInterface(Logic(width: 8));
    final delay = ValidOnlyDelay(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      latency: 2,
    );
    await delay.build();
    unawaited(Simulator.run());
    reset.inject(1);
    upstream.valid.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    final inputs = [(0x11, true), (0, false), (0x22, true)];
    final expected = <int?>[null];
    for (final (value, valid) in inputs) {
      upstream.data.inject(value);
      upstream.valid.inject(valid ? 1 : 0);
      expected.add(valid ? value : null);
      await clk.nextPosedge;
      final output = expected.removeAt(0);
      expect(downstream.valid.value.toBool(), output != null);
      if (output != null) {
        expect(downstream.data.value.toInt(), output);
      }
    }
    await Simulator.endSimulation();
  });

  test('holds every stage on stall and flushes in-flight validity', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final advance = Logic();
    final flush = Logic();
    final upstream = ValidOnlyInterface(Logic(width: 8));
    final downstream = ValidOnlyInterface(Logic(width: 8));
    final delay = ValidOnlyDelay(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      latency: 2,
      advance: advance,
      flush: flush,
    );
    await delay.build();
    expect(delay.timing.stallability, PipelineStallability.globalAdvance);
    expect(delay.timing.supportsFlush, isTrue);
    unawaited(Simulator.run());
    reset.inject(1);
    advance.inject(0);
    flush.inject(0);
    upstream.valid.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.data.inject(0x11);
    upstream.valid.inject(1);
    advance.inject(1);
    await clk.nextPosedge;
    expect(downstream.valid.value.toBool(), isFalse);

    upstream.data.inject(0x22);
    advance.inject(0);
    await clk.nextPosedge;
    expect(downstream.valid.value.toBool(), isFalse);

    advance.inject(1);
    await clk.nextPosedge;
    expect(downstream.valid.value.toBool(), isTrue);
    expect(downstream.data.value.toInt(), 0x11);

    await clk.nextPosedge;
    expect(downstream.valid.value.toBool(), isTrue);
    expect(downstream.data.value.toInt(), 0x22);

    flush.inject(1);
    advance.inject(0);
    await clk.nextPosedge;
    expect(downstream.valid.value.toBool(), isFalse);
    await Simulator.endSimulation();
  });
}
