// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_memory_benchmark_test.dart
// Tests the synchronous-memory benchmark runner.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';

import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

import '../../../tool/benchmarks/synchronous_memory_benchmark.dart'
    as benchmark;

void main() {
  tearDown(Simulator.reset);

  test('both memory benchmark backings complete the same workload',
      timeout: const Timeout(Duration(minutes: 2)), () async {
    final results = <Map<String, dynamic>>[];
    for (final software in [false, true]) {
      // Check the workload and JSON here, not whole-process memory usage.
      await Simulator.reset();
      final output = <String>[];
      await runZoned(
        () => benchmark.main([
          '--depth=8',
          '--cycles=32',
          if (software) '--software',
        ]),
        zoneSpecification: ZoneSpecification(
            print: (self, parent, zone, line) => output.add(line)),
      );
      results.add(jsonDecode(output.single) as Map<String, dynamic>);
    }
    expect(results[0]['checksum'], results[1]['checksum']);
    expect(results[0]['cycles'], 32);
    expect(results[1]['simulation_us'], greaterThan(0));
  });
}
