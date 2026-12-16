// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_counted_queue_icarus_test.dart
// Compiles counted wide queue storage with Icarus Verilog.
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

CompactedLanes<Logic> _countedLanes(String name) => CompactedLanes<Logic>(
      TypedLogicArray<Logic, LogicValue>(
        [3],
        ({name}) => Logic(name: name, width: 16),
        name: name,
      ),
      countWidth: 3,
      name: name,
    );

void main() {
  test('non-power-of-two counted queue compiles in Icarus', () async {
    final queue = ReadyValidCountedQueue(
      clk: Logic(),
      reset: Logic(),
      flush: Logic(),
      upstream: ReadyValidInterface(_countedLanes('input')),
      downstream: ReadyValidInterface(_countedLanes('output')),
      dequeueCount: Logic(width: 3),
      capacity: 5,
    );
    await queue.build();
    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_counted_queue_');
    final sourcePath = '${directory.path}/counted_queue.sv';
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

  test('banked counted queue compiles in Icarus', () async {
    final queue = ReadyValidCountedQueue(
      clk: Logic(),
      reset: Logic(),
      flush: Logic(),
      upstream: ReadyValidInterface(_countedLanes('bankedInput')),
      downstream: ReadyValidInterface(_countedLanes('bankedOutput')),
      dequeueCount: Logic(width: 3),
      capacity: 6,
      bankingTopology: CountedQueueBankingTopology(
        capacity: 6,
        laneCount: 3,
        bankCount: 3,
      ),
    );
    await queue.build();
    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_banked_counted_queue_');
    final sourcePath = '${directory.path}/banked_counted_queue.sv';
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
