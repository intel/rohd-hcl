// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_framed_resource_owner_icarus_test.dart
// Compiles packet-scoped resource ownership with Icarus Verilog.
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
  test('framed resource owner compiles in Icarus', () async {
    final upstream =
        IrrevocableReadyValidInterface(Frame(Logic(width: 8, name: 'payload')));
    final owner = ReadyValidFramedResourceOwner(
      clk: Logic(),
      reset: Logic(),
      cancel: Logic(),
      upstream: upstream,
      downstream: ReadyValidInterface(upstream.data.clone()),
      allocation:
          IrrevocableReadyValidInterface(Logic(name: 'resource', width: 2)),
      release: ReadyValidInterface(TagRelease(tagWidth: 2)),
      resourceCount: 4,
      isFirst: (frame) => Const(1),
      isFinal: (frame) => frame.last,
    );
    await owner.build();
    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_framed_owner_');
    final sourcePath = '${directory.path}/framed_resource_owner.sv';
    try {
      File(sourcePath).writeAsStringSync(owner.dumpSystemVerilog());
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
