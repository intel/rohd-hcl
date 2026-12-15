// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_thermometer_pop_fifo_icarus_test.dart
// Icarus compilation coverage for thermometer-pop FIFO hardware.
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
  test('compiles a banked thermometer-pop FIFO in Icarus', () async {
    final fifo = ReadyValidThermometerPopFifo(
      clk: Logic(),
      reset: Logic(),
      upstream: ReadyAndValidInterface(Logic(name: 'input', width: 16)),
      popMask: Logic(width: 3),
      laneCount: 3,
      capacity: 6,
    );
    await fifo.build();
    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_thermometer_fifo_');
    final sourcePath = '${directory.path}/thermometer_fifo.sv';
    try {
      File(sourcePath).writeAsStringSync(fifo.dumpSystemVerilog());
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
