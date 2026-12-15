// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// lifo_icarus_test.dart
// Compiles register-backed LIFO modules with Icarus Verilog.
//
// 2026 August 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

Future<void> _compiles(Module module, String name) async {
  await module.build();
  final directory = Directory.systemTemp.createTempSync('rohd_hcl_lifo_');
  final sourcePath = '${directory.path}/$name.sv';
  try {
    File(sourcePath).writeAsStringSync(module.dumpSystemVerilog());
    if (!SimCompare.canRunIcarus(buildOnly: true)) {
      return;
    }
    final result =
        Process.runSync('iverilog', ['-g2012', '-tnull', sourcePath]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  } finally {
    directory.deleteSync(recursive: true);
  }
}

void main() {
  test('LIFO modules compile in Icarus', () async {
    await _compiles(
        Lifo<Logic>(Logic(), Logic(),
            pushEnable: Logic(),
            pushData: Logic(width: 8),
            popEnable: Logic(),
            replaceTopEnable: Logic(),
            replaceTopData: Logic(width: 8),
            depth: 3),
        'lifo');
    await _compiles(
        ReadyValidLifo<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: ReadyAndValidInterface<Logic>(Logic(width: 8)),
            downstream: ReadyAndValidInterface<Logic>(Logic(width: 8)),
            depth: 3),
        'ready_valid_lifo');
  });
}
