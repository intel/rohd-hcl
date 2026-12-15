// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// miss_status_table_icarus_test.dart
// Compiles split memory-backed miss-status storage with Icarus Verilog.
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
  test('memory-backed miss-status table compiles in Icarus', () async {
    final acquire = ReadyAndValidInterface<MissStatusEntry<Logic>>(
        MissStatusEntry(Logic(name: 'metadata', width: 8),
            lineAddressWidth: 8, transactionTagWidth: 2, mergeCountWidth: 2));
    final dut = MissStatusTable(
      clk: Logic(),
      reset: Logic(),
      acquire: acquire,
      release: ReadyAndValidInterface(TagRelease(tagWidth: 2)),
      issue: ReadyAndValidInterface(TagRelease(tagWidth: 2)),
      complete: ReadyAndValidInterface(TagRelease(tagWidth: 2)),
      lookupEnable: Logic(),
      lookupLineAddress: Logic(width: 8),
      capacity: 4,
      maximumMerges: 3,
      readLatency: 2,
    );
    await dut.build();

    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_sync_mshr_');
    final sourcePath = '${directory.path}/miss_status_table.sv';
    try {
      File(sourcePath).writeAsStringSync(dut.dumpSystemVerilog());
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
