// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_shared_multi_queue_icarus_test.dart
// Compiles the shared multi-queue with Icarus Verilog.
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
  test('shared multi-queue compiles in Icarus', () async {
    final queue = ReadyValidSharedMultiQueue<Logic>(
      clk: Logic(),
      reset: Logic(),
      flush: Logic(),
      enqueue: ReadyAndValidInterface(
        PoolRequest(
          Logic(width: 8, name: 'sharedQueueData'),
          poolCount: 3,
        ),
      ),
      dequeueRequest:
          ReadyAndValidInterface(Logic(width: 2, name: 'selectedQueue')),
      dequeueResponse: ReadyValidInterface(
        PoolRequest(
          Logic(width: 8, name: 'sharedQueueData'),
          poolCount: 3,
        ),
      ),
      queueCount: 3,
      capacity: 5,
    );
    await queue.build();
    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_shared_multi_queue_');
    final sourcePath = '${directory.path}/shared_multi_queue.sv';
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
