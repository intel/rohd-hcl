// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_parallel_associative_memory_icarus_test.dart
// Compiles synchronous parallel associative memory with Icarus Verilog.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/memory/associative/synchronous_associative_lookup_port_interface.dart';
import 'package:rohd_hcl/rohd_hcl.dart'
    hide SynchronousAssociativeLookupPortInterface;
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

void main() {
  test('synchronous parallel associative memory compiles in Icarus', () async {
    final update =
        TypedAssociativeUpdatePortInterface(Logic(width: 8), indexWidth: 2);
    final lookup = SynchronousAssociativeLookupPortInterface(Logic(width: 8),
        indexWidth: 2, matchEntryCount: 4);
    final binding = synchronousParallelAssociativeMemoryFunctor(
      clk: Logic(),
      reset: Logic(),
      updatePorts: [update],
      lookupPorts: [lookup],
      entryCount: 4,
      lookupLatency: 2,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: AssociativeMatchSelection.highestIndex,
      resultShape: AssociativeResultShape.matchVectorAndSelectedIndex,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
      updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
      requiredResetBehavior: AssociativeMemoryResetBehavior.clearValidity,
      name: 'synchronous_parallel_cam',
    );
    final memory = binding.memory!;
    await memory.build();
    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_synchronous_cam_');
    final sourcePath = '${directory.path}/synchronous_parallel_cam.sv';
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
