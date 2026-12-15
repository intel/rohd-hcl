// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_fifo_id_tracker_icarus_test.dart
// Icarus compilation coverage for FIFO ID presence tracking.
//
// 2026 October 30
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

void main() {
  test('compiles a duplicate-aware FIFO ID tracker in Icarus', () async {
    final tracker = ReadyValidFifoIdTracker(
      clk: Logic(),
      reset: Logic(),
      upstream: ReadyAndValidInterface(
        Tagged(Logic(name: 'payload', width: 8), tagWidth: 2),
      ),
      popMask: Logic(width: 3),
      idCount: 4,
      laneCount: 3,
      capacity: 4,
    );
    await tracker.build();
    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_fifo_id_tracker_');
    final sourcePath = '${directory.path}/fifo_id_tracker.sv';
    try {
      File(sourcePath).writeAsStringSync(tracker.dumpSystemVerilog());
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
