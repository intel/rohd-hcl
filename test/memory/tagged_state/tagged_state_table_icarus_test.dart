// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_state_table_icarus_test.dart
// Compiles memory-backed tagged state with Icarus Verilog.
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
  test('memory-backed tagged state table compiles in Icarus', () async {
    final dut = TaggedStateTable<Logic>(
      clk: Logic(),
      reset: Logic(),
      write: ReadyAndValidInterface(Tagged(Logic(width: 8), tagWidth: 2)),
      release: ReadyAndValidInterface(TagRelease(tagWidth: 2)),
      lookupEnable: Logic(),
      lookupTag: Logic(width: 2),
      capacity: 4,
      readLatency: 2,
    );
    await dut.build();

    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_sync_tagged_state_');
    final sourcePath = '${directory.path}/tagged_state_table.sv';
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
