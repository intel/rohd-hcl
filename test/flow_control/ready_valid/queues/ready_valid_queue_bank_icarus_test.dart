// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_queue_bank_icarus_test.dart
// Compiles a private ready/valid queue bank with Icarus Verilog.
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
  test('queue bank compiles in Icarus', () async {
    final enqueue = ReadyAndValidInterface<PoolRequest<Logic>>(
      PoolRequest(Logic(width: 16), poolCount: 4),
    );
    final bank = ReadyValidQueueBank(
      clk: Logic(),
      reset: Logic(),
      enqueue: enqueue,
      downstreams: [
        for (var queue = 0; queue < 4; queue++)
          ReadyAndValidInterface<Logic>(
            Logic(width: 16, name: 'data_$queue'),
          ),
      ],
      storageDepth: 4,
    );
    await bank.build();
    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_queue_bank_');
    final sourcePath = '${directory.path}/queue_bank.sv';
    try {
      File(sourcePath).writeAsStringSync(bank.dumpSystemVerilog());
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
