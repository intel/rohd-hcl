// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_foundation_icarus_test.dart
// Compiles the typed credit foundations with Icarus Verilog.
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
  Future<void> compiles(Module module, String fileName) async {
    await module.build();
    final directory = Directory.systemTemp.createTempSync('rohd_hcl_credit_');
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

  test('new typed credit hierarchies compile in Icarus', () async {
    final countedReturns = ReadyAndValidInterface<CreditReturnEvent>(
        CreditReturnEvent(countWidth: 2));
    await compiles(
        ReadyValidCreditGate<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream:
                ReadyAndValidInterface<Logic>(Logic(name: 'request', width: 8)),
            downstream:
                ReadyAndValidInterface<Logic>(Logic(name: 'request', width: 8)),
            creditReturns: countedReturns,
            costGenerator: (data) => data.getRange(0, 2),
            maximumCredits: 3,
            initialCredits: 2),
        'ready_valid_credit_gate');

    final multiPoolReturns = ReadyAndValidInterface<CreditReturnEvent>(
        CreditReturnEvent(countWidth: 2, poolCount: 2));
    await compiles(
        ReadyValidMultiPoolCreditGate<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream:
                ReadyAndValidInterface<Logic>(Logic(name: 'request', width: 8)),
            downstream:
                ReadyAndValidInterface<Logic>(Logic(name: 'request', width: 8)),
            creditReturns: multiPoolReturns,
            requirementGenerator: (data) =>
                [data.getRange(0, 2), data.getRange(2, 4)],
            maximumCredits: [3, 3],
            initialCredits: [2, 2]),
        'ready_valid_multi_pool_credit_gate');

    await compiles(
        CreditReturnCoalescer(
            clk: Logic(),
            reset: Logic(),
            creditReturned: Logic(),
            returnOutput: ReadyAndValidInterface<CreditReturnEvent>(
                CreditReturnEvent(countWidth: 3, poolCount: 2)),
            maximumPending: 7,
            maximumBatch: 3,
            pool: 1),
        'credit_return_coalescer_typed');

    await compiles(
        GrayCumulativeCreditCdc(
            sourceClk: Logic(),
            destinationClk: Logic(),
            sourceReset: Logic(),
            destinationReset: Logic(),
            sourceCreditReturned: Logic(),
            sourceQuiesce: Logic(),
            downstream: ReadyAndValidInterface<CreditReturnEvent>(
                CreditReturnEvent(countWidth: 4)),
            counterWidth: 4),
        'gray_cumulative_credit_cdc');

    await compiles(
        CreditToReadyValidAdapter<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: CreditInterface<Logic>(Logic(name: 'payload', width: 8)),
            downstream:
                ReadyAndValidInterface<Logic>(Logic(name: 'payload', width: 8)),
            depth: 2),
        'credit_to_ready_valid_adapter_logic');

    final threePoolLink = MultiPoolCreditInterface<Logic>(
        Logic(name: 'payload', width: 8),
        poolCount: 3);
    await compiles(
        MultiPoolCreditToReadyValidAdapter<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: threePoolLink,
            downstreams: List.generate(
                3,
                (_) => ReadyAndValidInterface<Logic>(
                    Logic(name: 'payload', width: 8))),
            depthPerPool: 2),
        'multi_pool_credit_to_ready_valid_adapter_logic');

    final sharedPoolLink = MultiPoolCreditInterface<Logic>(
        Logic(name: 'payload', width: 8),
        poolCount: 3);
    await compiles(
        SharedPoolCreditToReadyValidAdapter<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: sharedPoolLink,
            downstreams: List.generate(
                3,
                (_) => ReadyAndValidInterface<Logic>(
                    Logic(name: 'payload', width: 8))),
            totalCapacity: 4),
        'shared_pool_credit_to_ready_valid_adapter_logic');

    await compiles(
        CreditAsyncFifoBridge<Logic>(
            writeClk: Logic(),
            readClk: Logic(),
            writeReset: Logic(),
            readReset: Logic(),
            upstream: CreditInterface<Logic>(Logic(name: 'payload', width: 8)),
            downstream:
                ReadyAndValidInterface<Logic>(Logic(name: 'payload', width: 8)),
            depth: 2),
        'credit_async_fifo_bridge');
  });
}
