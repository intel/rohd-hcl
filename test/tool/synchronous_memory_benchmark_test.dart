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

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('both memory benchmark backings complete the same workload',
      timeout: const Timeout(Duration(minutes: 2)), () async {
    final results = <Map<String, dynamic>>[];
    for (final software in [false, true]) {
      final result = await Process.run(Platform.resolvedExecutable, [
        'run',
        'tool/synchronous_memory_benchmark.dart',
        '--depth=8',
        '--cycles=32',
        if (software) '--software',
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      results.add(jsonDecode(result.stdout as String) as Map<String, dynamic>);
    }
    expect(results[0]['checksum'], results[1]['checksum']);
    expect(results[0]['cycles'], 32);
    expect(results[1]['simulation_us'], greaterThan(0));
  });
}
