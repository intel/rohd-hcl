// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_carry_save_multiplier_icarus_test.dart
// Tests for Ready Valid Carry Save Multiplier Icarus.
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
  test('credit-backed multiplier compiles in Icarus', () async {
    final dut = ReadyValidCarrySaveMultiplier(
      clk: Logic(),
      reset: Logic(),
      multiplicand: ValidThenReadyInterface(Logic(width: 4)),
      multiplier: ValidThenReadyInterface(Logic(width: 4)),
      product: ReadyValidInterface(Logic(width: 8)),
      flush: Logic(),
    );
    await dut.build();
    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_ready_valid_multiplier_');
    final sourcePath = '${directory.path}/ready_valid_multiplier.sv';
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
