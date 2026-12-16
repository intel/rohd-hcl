// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_cached_head_shared_multi_queue_icarus_test.dart
// Compiles the cached-head shared multi-queue with Icarus Verilog.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

void main() {
  test('cached-head shared multi-queue compiles in Icarus', () async {
    final queue = ReadyValidCachedHeadSharedMultiQueue<Logic>(
      clk: Logic(),
      reset: Logic(),
      flush: Logic(),
      enqueue: ReadyAndValidInterface(
        PoolRequest(
          Logic(width: 16, name: 'cachedHeadData'),
          poolCount: 4,
        ),
      ),
      dequeueRequest:
          ReadyAndValidInterface(Logic(width: 2, name: 'selectedQueue')),
      queueCount: 4,
      capacity: 7,
    );
    await queue.build();
    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_cached_head_queue_');
    final sourcePath = '${directory.path}/cached_head_queue.sv';
    try {
      File(sourcePath).writeAsStringSync(queue.dumpSystemVerilog());
      if (!SimCompare.canRunIcarus(buildOnly: true)) {
        return;
      }
      final result =
          Process.runSync('iverilog', ['-g2012', '-tnull', sourcePath]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    } finally {
      directory.deleteSync(recursive: true);
    }
  });
}
