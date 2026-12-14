// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_memory_icarus_test.dart
// Compiles generated synchronous-memory RTL with Icarus Verilog.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../environment/icarus_test_utils.dart';

void main() {
  test('generated synchronous register-file RTL compiles in Icarus', () async {
    final dut = SynchronousRegisterFile(
      Logic(),
      Logic(),
      [DataPortInterface(16, 2)],
      [SynchronousReadDataPortInterface(16, 2)],
      entryCount: 4,
    );
    await dut.build();

    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_sync_memory_');
    final sourcePath = '${directory.path}/synchronous_memory.sv';
    try {
      File(sourcePath).writeAsStringSync(dut.dumpSystemVerilog());
      if (!canRunIcarus(buildOnly: true)) {
        return;
      }
      final result =
          Process.runSync('iverilog', ['-g2012', '-tnull', sourcePath]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    } finally {
      directory.deleteSync(recursive: true);
    }
  });

  test('generated synchronous register-file RTL matches the operation vector',
      () async {
    final dut = SynchronousRegisterFile(
      Logic(),
      Logic(),
      [DataPortInterface(16, 2)],
      [SynchronousReadDataPortInterface(16, 2)],
      entryCount: 4,
    );
    await dut.build();

    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'wr_en_0': 0,
        'wr_addr_0': 0,
        'wr_data_0': 0,
        'rd_en_0': 0,
        'rd_addr_0': 0,
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'wr_en_0': 0,
        'wr_addr_0': 0,
        'wr_data_0': 0,
        'rd_en_0': 0,
        'rd_addr_0': 0,
      }, {
        'rd_valid_0': 0,
        'rd_data_0': 0,
      }),
      Vector({
        'clk': 0,
        'reset': 0,
        'wr_en_0': 1,
        'wr_addr_0': 2,
        'wr_data_0': 0x5a5a,
        'rd_en_0': 0,
        'rd_addr_0': 0,
      }, {
        'rd_valid_0': 0,
        'rd_data_0': 0,
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'wr_en_0': 1,
        'wr_addr_0': 2,
        'wr_data_0': 0x5a5a,
        'rd_en_0': 0,
        'rd_addr_0': 0,
      }, {
        'rd_valid_0': 0,
        'rd_data_0': 0,
      }),
      Vector({
        'clk': 0,
        'reset': 0,
        'wr_en_0': 0,
        'wr_addr_0': 0,
        'wr_data_0': 0,
        'rd_en_0': 1,
        'rd_addr_0': 2,
      }, {
        'rd_valid_0': 0,
        'rd_data_0': 0,
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'wr_en_0': 0,
        'wr_addr_0': 0,
        'wr_data_0': 0,
        'rd_en_0': 1,
        'rd_addr_0': 2,
      }, {
        'rd_valid_0': 1,
        'rd_data_0': 0x5a5a,
      }),
    ];

    await SimCompare.checkFunctionalVector(dut, vectors);
    checkIverilogVector(dut, vectors);
  });
}
