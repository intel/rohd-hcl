// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// reference_counted_associative_table_icarus_test.dart
// Compiles reference-counted associative storage with Icarus Verilog.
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
  test('reference-counted associative table compiles in Icarus', () async {
    final table = ReferenceCountedAssociativeTable(
        clk: Logic(),
        reset: Logic(),
        acquireEnable: Logic(),
        acquireTag: Logic(width: 8),
        releaseEnable: Logic(),
        releaseIndex: Logic(width: 2),
        lookupTag: Logic(width: 8),
        capacity: 3,
        maximumReferences: 7);
    await table.build();
    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_ref_table_');
    final sourcePath = '${directory.path}/reference_counted_table.sv';
    try {
      File(sourcePath).writeAsStringSync(table.dumpSystemVerilog());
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
