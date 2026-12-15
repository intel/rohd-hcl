// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_iterative_divider_icarus_test.dart
// Tests for Ready Valid Iterative Divider Icarus.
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
  test('ready-valid iterative divider compiles in Icarus', () async {
    final dut = ReadyValidIterativeDivider(
      clk: Logic(),
      reset: Logic(),
      upstream: ValidThenReadyInterface(DivisionRequest(dataWidth: 8)),
      downstream: ReadyValidInterface(DivisionResult(dataWidth: 8)),
    );
    await dut.build();
    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_ready_valid_divider_');
    final sourcePath = '${directory.path}/ready_valid_divider.sv';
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
