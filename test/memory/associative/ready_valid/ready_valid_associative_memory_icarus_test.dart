// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_associative_memory_icarus_test.dart
// Compiles the scheduled scan associative memory with Icarus Verilog.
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
  test('scheduled scan associative memory compiles in Icarus', () async {
    final lookupRequest =
        ReadyValidInterface(AssociativeLookupRequest(keyWidth: 8));
    final updateRequest = ReadyValidInterface(
        AssociativeUpdateRequest(keyWidth: 8, indexWidth: 2));
    final lookupResponse = IrrevocableReadyValidInterface(
        AssociativeLookupResponse(indexWidth: 2, entryCount: 4));
    final memory = ReadyValidSynchronousScanAssociativeMemory(
      clk: Logic(),
      reset: Logic(),
      lookupRequest: lookupRequest,
      updateRequest: updateRequest,
      lookupResponse: lookupResponse,
      entryCount: 4,
      readLatency: 1,
    );
    await memory.build();

    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_sram_scan_cam_');
    final sourcePath = '${directory.path}/sram_scan_cam.sv';
    try {
      File(sourcePath).writeAsStringSync(memory.dumpSystemVerilog());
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
