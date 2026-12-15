// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// associative_compositions_icarus_test.dart
// Compiles reusable associative compositions with Icarus Verilog.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

void _compile(Module module, String fileName) {
  final directory =
      Directory.systemTemp.createTempSync('rohd_hcl_associative_composition_');
  final sourcePath = '${directory.path}/$fileName.sv';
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
  test('indexed write bypass compiles in Icarus', () async {
    final dut = IndexedMemoryWriteBypass(
      readAddress: Logic(width: 3),
      backingData: Logic(width: 8),
      backingValid: Logic(),
      pendingWrites: [
        for (var index = 0; index < 3; index++)
          MemoryWriteRequest(dataWidth: 8, addrWidth: 3),
      ],
      pendingValidMask: Logic(width: 3),
    );
    await dut.build();
    _compile(dut, 'indexed_memory_write_bypass');
  });

  test('associative invalidator compiles in Icarus', () async {
    final dut = AssociativeInvalidator(
      clk: Logic(),
      reset: Logic(),
      load: Logic(),
      request: AssociativeInvalidationRequest(entryCount: 4),
      advance: StaticOrRuntimeParameter.runtime(Logic(), name: 'advance'),
      consumeCompletion:
          StaticOrRuntimeParameter.runtime(Logic(), name: 'consumeCompletion'),
    );
    await dut.build();
    _compile(dut, 'associative_invalidator');
  });

  test('SRAM scan associative core compiles in Icarus', () async {
    final dut = SynchronousScanAssociativeMemory(
      clk: Logic(),
      reset: Logic(),
      update: Logic(),
      updateRequest: AssociativeUpdateRequest(keyWidth: 8, indexWidth: 2),
      lookup: Logic(),
      lookupRequest: AssociativeLookupRequest(keyWidth: 8),
      consumeResponse:
          StaticOrRuntimeParameter.runtime(Logic(), name: 'consumeResponse'),
      entryCount: 4,
      readLatency: 2,
    );
    await dut.build();
    _compile(dut, 'sram_scan_associative_memory_core');
  });

  test('KV-cache block-table core compiles in Icarus', () async {
    final dut = KvCacheBlockTable(
      clk: Logic(),
      reset: Logic(),
      install: Logic(),
      binding: KvCacheBlockBinding(
          entryCount: 5,
          sequenceIdWidth: 2,
          logicalBlockWidth: 3,
          physicalBlockWidth: 4,
          referenceCountWidth: 2),
      lookup: Logic(),
      lookupRequest:
          KvCacheBlockLookup(sequenceIdWidth: 2, logicalBlockWidth: 3),
      consumeResult:
          StaticOrRuntimeParameter.runtime(Logic(), name: 'consumeResult'),
      invalidate: Logic(),
      invalidation: AssociativeInvalidationRequest(entryCount: 5),
      consumeInvalidationCompletion: StaticOrRuntimeParameter.runtime(Logic(),
          name: 'consumeInvalidationCompletion'),
    );
    await dut.build();
    _compile(dut, 'kv_cache_block_table_core');
  });
}
