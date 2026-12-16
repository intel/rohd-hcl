// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// iterative_bipartite_arbiter_icarus_test.dart
// Compiles iterative matching with Icarus Verilog.
//
// 2026 September 8
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

void main() {
  test('iSLIP arbiter compiles in Icarus', () async {
    final arbiter = IterativeBipartiteArbiter(
      clk: Logic(),
      reset: Logic(),
      requests: Logic(width: 12),
      committed: Logic(width: 12),
      inputCount: 4,
      outputCount: 3,
      iterationCount: 3,
      policy: IterativeBipartiteArbiterPolicy.iSlip,
    );
    await arbiter.build();
    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_iterative_arbiter_');
    final sourcePath = '${directory.path}/iterative_arbiter.sv';
    try {
      File(sourcePath).writeAsStringSync(arbiter.dumpSystemVerilog());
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
