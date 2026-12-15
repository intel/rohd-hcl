// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_kv_cache_block_table_icarus_test.dart
// Tests for Kv Cache Block Table Icarus.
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
  tearDown(() async {
    await Simulator.reset();
  });

  test('nested KV block table compiles in Icarus', () async {
    final harness = _KvBlockTableHarness(
      clk: Logic(),
      reset: Logic(),
      binding: KvCacheBlockBinding(
        entryCount: 4,
        sequenceIdWidth: 2,
        logicalBlockWidth: 2,
        physicalBlockWidth: 3,
        referenceCountWidth: 2,
      ),
      bindingValid: Logic(),
      lookup: KvCacheBlockLookup(
        sequenceIdWidth: 2,
        logicalBlockWidth: 2,
      ),
      lookupValid: Logic(),
      lookupResultReady: Logic(),
      invalidation: AssociativeInvalidationRequest(entryCount: 4),
      invalidationValid: Logic(),
      invalidationCompletionReady: Logic(),
    );
    await harness.build();

    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_kv_block_table_');
    final sourcePath = '${directory.path}/kv_block_table_harness.sv';
    try {
      final systemVerilog = harness.dumpSystemVerilog();
      expect(systemVerilog, contains('module KvBlockTableHarness'));
      expect(systemVerilog, contains('module ReadyValidKvCacheBlockTable_'));
      File(sourcePath).writeAsStringSync(systemVerilog);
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

class _KvBlockTableHarness extends Module {
  _KvBlockTableHarness({
    required Logic clk,
    required Logic reset,
    required KvCacheBlockBinding binding,
    required Logic bindingValid,
    required KvCacheBlockLookup lookup,
    required Logic lookupValid,
    required Logic lookupResultReady,
    required AssociativeInvalidationRequest invalidation,
    required Logic invalidationValid,
    required Logic invalidationCompletionReady,
  }) : super(definitionName: 'KvBlockTableHarness') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    binding = addTypedInput('binding', binding);
    bindingValid = addInput('bindingValid', bindingValid);
    lookup = addTypedInput('lookup', lookup);
    lookupValid = addInput('lookupValid', lookupValid);
    lookupResultReady = addInput('lookupResultReady', lookupResultReady);
    invalidation = addTypedInput('invalidation', invalidation);
    invalidationValid = addInput('invalidationValid', invalidationValid);
    invalidationCompletionReady = addInput(
      'invalidationCompletionReady',
      invalidationCompletionReady,
    );

    final bindingLink = ValidThenReadyInterface(binding.clone());
    final lookupLink = ValidThenReadyInterface(lookup.clone());
    final lookupResultLink = ReadyValidInterface(
      KvCacheBlockLookupResult(
        entryCount: 4,
        physicalBlockWidth: 3,
        referenceCountWidth: 2,
        name: 'lookupResultLink',
      ),
    );
    final invalidationLink = ValidThenReadyInterface(invalidation.clone());
    final completionLink =
        ReadyValidInterface(Logic(name: 'invalidationCompletionLink'));
    bindingLink.data <= binding;
    bindingLink.valid <= bindingValid;
    lookupLink.data <= lookup;
    lookupLink.valid <= lookupValid;
    lookupResultLink.ready <= lookupResultReady;
    invalidationLink.data <= invalidation;
    invalidationLink.valid <= invalidationValid;
    completionLink.ready <= invalidationCompletionReady;

    final table = ReadyValidKvCacheBlockTable(
      clk: clk,
      reset: reset,
      bindings: bindingLink,
      lookups: lookupLink,
      lookupResults: lookupResultLink,
      invalidations: invalidationLink,
      invalidationCompletions: completionLink,
      entryCount: 4,
      sequenceIdWidth: 2,
      logicalBlockWidth: 2,
      physicalBlockWidth: 3,
      referenceCountWidth: 2,
    );

    addOutput('bindingReady') <= bindingLink.ready;
    addOutput('lookupReady') <= lookupLink.ready;
    final lookupResult =
        addTypedOutput('lookupResult', lookupResultLink.data.clone);
    lookupResult <= lookupResultLink.data;
    addOutput('lookupResultValid') <= lookupResultLink.valid;
    addOutput('invalidationReady') <= invalidationLink.ready;
    addOutput('invalidationCompletionValid') <= completionLink.valid;
    addOutput('invalidationBusy') <= table.invalidationBusy;
  }
}
