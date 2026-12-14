// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_bank_admission_test.dart
// Tests explicit bank admission grants.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../environment/icarus_test_utils.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('emits explicit grants for each bank conflict policy', () async {
    Future<void> check(
      SynchronousMemoryBankConflictPolicy policy,
      List<int> expected,
    ) async {
      await Simulator.reset();
      final dut = MemoryBankAdmission(
        clk: Logic(),
        reset: Logic(),
        requestValid: [Logic(), Logic(), Logic()],
        addresses: [Logic(width: 4), Logic(width: 4), Logic(width: 4)],
        bankCount: 2,
        policy: policy,
      );
      await dut.build();

      await SimCompare.checkFunctionalVector(dut, [
        Vector({
          'clk': 0,
          'reset': 0,
          'requestValid_0': 1,
          'requestValid_1': 1,
          'requestValid_2': 1,
          'address_0': 0,
          'address_1': 2,
          'address_2': 1,
        }, {
          'grant_0': expected[0],
          'grant_1': expected[1],
          'grant_2': expected[2],
        }),
      ]);
    }

    await check(SynchronousMemoryBankConflictPolicy.disallow, [0, 0, 1]);
    await check(SynchronousMemoryBankConflictPolicy.lowestPortWins, [1, 0, 1]);
    await check(SynchronousMemoryBankConflictPolicy.stall, [0, 0, 0]);
  });

  test('ignores inactive ports and maps every address into a single bank',
      () async {
    Future<void> check({
      required int bankCount,
      required SynchronousMemoryBankConflictPolicy policy,
      required List<int> valid,
      required List<int> addresses,
      required List<int> expected,
    }) async {
      await Simulator.reset();
      final dut = MemoryBankAdmission(
        clk: Logic(),
        reset: Logic(),
        requestValid: [
          for (var index = 0; index < valid.length; index++) Logic()
        ],
        addresses: [
          for (var index = 0; index < addresses.length; index++) Logic(width: 4)
        ],
        bankCount: bankCount,
        policy: policy,
      );
      await dut.build();

      await SimCompare.checkFunctionalVector(dut, [
        Vector({
          'clk': 0,
          'reset': 0,
          for (var index = 0; index < valid.length; index++)
            'requestValid_$index': valid[index],
          for (var index = 0; index < addresses.length; index++)
            'address_$index': addresses[index],
        }, {
          for (var index = 0; index < expected.length; index++)
            'grant_$index': expected[index],
        }),
      ]);
    }

    await check(
      bankCount: 2,
      policy: SynchronousMemoryBankConflictPolicy.stall,
      valid: [1, 0],
      addresses: [0, 0],
      expected: [1, 0],
    );
    await check(
      bankCount: 1,
      policy: SynchronousMemoryBankConflictPolicy.disallow,
      valid: [1, 1],
      addresses: [0, 1],
      expected: [0, 0],
    );
    await check(
      bankCount: 3,
      policy: SynchronousMemoryBankConflictPolicy.stall,
      valid: [1],
      addresses: [2],
      expected: [1],
    );
  });

  test('constructs modulo bank admission at non-power-of-two geometry', () {
    expect(
      MemoryBankAdmission(
        clk: Logic(),
        reset: Logic(),
        requestValid: [Logic()],
        addresses: [Logic(width: 4)],
        bankCount: 3,
        mapping: SynchronousMemoryBankMapping.modulo,
        policy: SynchronousMemoryBankConflictPolicy.stall,
      ),
      isA<MemoryBankAdmission>(),
    );
  });

  test('routes writes and reads through bank-local storage', () async {
    final dut = BankedSynchronousMemory(
      Logic(),
      Logic(),
      [DataPortInterface(8, 3)],
      [SynchronousReadDataPortInterface(8, 3)],
      entryCount: 8,
      bankCount: 2,
    );
    await dut.build();

    await SimCompare.checkFunctionalVector(dut, [
      Vector({
        'clk': 0,
        'reset': 1,
        'wr_en_0': 0,
        'wr_addr_0': 0,
        'wr_data_0': 0,
        'rd_en_0': 0,
        'rd_addr_0': 0,
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'wr_en_0': 0,
        'wr_addr_0': 0,
        'wr_data_0': 0,
        'rd_en_0': 0,
        'rd_addr_0': 0,
      }, {
        'rd_valid_0': 0,
        'rd_data_0': 0,
      }),
      Vector({
        'clk': 0,
        'reset': 0,
        'wr_en_0': 1,
        'wr_addr_0': 2,
        'wr_data_0': 0x5a,
        'rd_en_0': 0,
        'rd_addr_0': 0,
      }, {
        'rd_valid_0': 0,
        'rd_data_0': 0,
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'wr_en_0': 1,
        'wr_addr_0': 2,
        'wr_data_0': 0x5a,
        'rd_en_0': 0,
        'rd_addr_0': 0,
      }, {
        'rd_valid_0': 0,
        'rd_data_0': 0,
      }),
      Vector({
        'clk': 0,
        'reset': 0,
        'wr_en_0': 0,
        'wr_addr_0': 0,
        'wr_data_0': 0,
        'rd_en_0': 1,
        'rd_addr_0': 2,
      }, {
        'rd_valid_0': 0,
        'rd_data_0': 0,
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'wr_en_0': 0,
        'wr_addr_0': 0,
        'wr_data_0': 0,
        'rd_en_0': 1,
        'rd_addr_0': 2,
      }, {
        'rd_valid_0': 1,
        'rd_data_0': 0x5a,
      }),
    ]);
  });

  test('routes odd addresses through a one-bank composition', () async {
    final dut = BankedSynchronousMemory(
      Logic(),
      Logic(),
      [DataPortInterface(8, 2)],
      [SynchronousReadDataPortInterface(8, 2)],
      entryCount: 4,
      bankCount: 1,
    );
    await dut.build();

    await SimCompare.checkFunctionalVector(dut, [
      Vector({
        'clk': 0,
        'reset': 1,
        'wr_en_0': 0,
        'wr_addr_0': 0,
        'wr_data_0': 0,
        'rd_en_0': 0,
        'rd_addr_0': 0,
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'wr_en_0': 0,
        'wr_addr_0': 0,
        'wr_data_0': 0,
        'rd_en_0': 0,
        'rd_addr_0': 0,
      }, {
        'rd_valid_0': 0,
        'rd_data_0': 0,
      }),
      Vector({
        'clk': 0,
        'reset': 0,
        'wr_en_0': 1,
        'wr_addr_0': 3,
        'wr_data_0': 0xa5,
        'rd_en_0': 0,
        'rd_addr_0': 0,
      }, {
        'rd_valid_0': 0,
        'rd_data_0': 0,
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'wr_en_0': 1,
        'wr_addr_0': 3,
        'wr_data_0': 0xa5,
        'rd_en_0': 0,
        'rd_addr_0': 0,
      }, {
        'rd_valid_0': 0,
        'rd_data_0': 0,
      }),
      Vector({
        'clk': 0,
        'reset': 0,
        'wr_en_0': 0,
        'wr_addr_0': 0,
        'wr_data_0': 0,
        'rd_en_0': 1,
        'rd_addr_0': 3,
      }, {
        'rd_valid_0': 0,
        'rd_data_0': 0,
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'wr_en_0': 0,
        'wr_addr_0': 0,
        'wr_data_0': 0,
        'rd_en_0': 1,
        'rd_addr_0': 3,
      }, {
        'rd_valid_0': 1,
        'rd_data_0': 0xa5,
      }),
    ]);
  });

  test('generated banked RTL compiles in Icarus', () async {
    final dut = BankedSynchronousMemory(
      Logic(),
      Logic(),
      [DataPortInterface(8, 3)],
      [SynchronousReadDataPortInterface(8, 3)],
      entryCount: 8,
      bankCount: 2,
    );
    await dut.build();

    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_banked_memory_');
    final sourcePath = '${directory.path}/banked_memory.sv';
    try {
      File(sourcePath).writeAsStringSync(dut.dumpSystemVerilog());
      if (!canRunIcarus(buildOnly: true)) {
        return;
      }
      final result =
          Process.runSync('iverilog', ['-g2012', '-tnull', sourcePath]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    } finally {
      directory.deleteSync(recursive: true);
    }
  });

  test('generated generalized banked RTL compiles in Icarus', () async {
    final dut = BankedSynchronousMemory(
      Logic(),
      Logic(),
      [DataPortInterface(8, 3), DataPortInterface(8, 3)],
      [
        SynchronousReadDataPortInterface(8, 3),
        SynchronousReadDataPortInterface(8, 3),
      ],
      entryCount: 8,
      bankCount: 2,
      multiPortMemoryFunctor: multiPortSynchronousMemoryFunctor,
    );
    await dut.build();

    final directory =
        Directory.systemTemp.createTempSync('rohd_hcl_banked_multi_port_');
    final sourcePath = '${directory.path}/banked_multi_port.sv';
    try {
      File(sourcePath).writeAsStringSync(dut.dumpSystemVerilog());
      if (!canRunIcarus(buildOnly: true)) {
        return;
      }
      final result =
          Process.runSync('iverilog', ['-g2012', '-tnull', sourcePath]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    } finally {
      directory.deleteSync(recursive: true);
    }
  });

  test('supports modulo mapping and an alternate backing functor', () async {
    final dut = BankedSynchronousMemory(
      Logic(),
      Logic(),
      [DataPortInterface(8, 4)],
      [SynchronousReadDataPortInterface(8, 4)],
      entryCount: 9,
      bankCount: 3,
      bankMapping: SynchronousMemoryBankMapping.modulo,
      readUnderWrite: SynchronousRamReadUnderWrite.writeFirst,
      memoryFunctor: synchronousMemoryModelFunctor,
    );
    await dut.build();
    expect(dut.memoryFunctor.identity, 'sparseModel');
    expect(dut.subModules.map((module) => module.name),
        contains('banked_synchronous_memory_bank_2'));
  });

  test('preserves masked multi-port banked requests', () async {
    final dut = BankedSynchronousMemory(
      Logic(),
      Logic(),
      [
        MaskedDataPortInterface(16, 3),
        MaskedDataPortInterface(16, 3),
      ],
      [SynchronousReadDataPortInterface(16, 3)],
      entryCount: 8,
      bankCount: 2,
      bankConflictPolicy: SynchronousMemoryBankConflictPolicy.lowestPortWins,
    );
    await dut.build();

    expect(dut.admissionGrants, hasLength(3));
    expect(dut.dumpSystemVerilog(), contains('admissionGrant_0'));
  });

  test('routes generalized multi-port backing through each bank', () async {
    final dut = BankedSynchronousMemory(
      Logic(),
      Logic(),
      [
        MaskedDataPortInterface(16, 4),
        DataPortInterface(16, 4),
      ],
      [
        SynchronousReadDataPortInterface(16, 4),
        SynchronousReadDataPortInterface(16, 4),
      ],
      entryCount: 16,
      bankCount: 2,
      bankConflictPolicy: SynchronousMemoryBankConflictPolicy.lowestPortWins,
      multiPortMemoryFunctor: multiPortSynchronousMemoryFunctor,
    );
    await dut.build();

    expect(dut.admissionGrants, hasLength(4));
    expect(dut.dumpSystemVerilog(), contains('MultiPortSynchronousMemory'));
  });

  test('executes independent generalized operations across banks', () async {
    final dut = BankedSynchronousMemory(
      Logic(),
      Logic(),
      [
        DataPortInterface(8, 3),
        DataPortInterface(8, 3),
      ],
      [
        SynchronousReadDataPortInterface(8, 3),
        SynchronousReadDataPortInterface(8, 3),
      ],
      entryCount: 8,
      bankCount: 2,
      multiPortMemoryFunctor: multiPortSynchronousMemoryFunctor,
    );
    await dut.build();

    await SimCompare.checkFunctionalVector(dut, [
      Vector({
        'clk': 0,
        'reset': 1,
        'wr_en_0': 0,
        'wr_addr_0': 0,
        'wr_data_0': 0,
        'wr_en_1': 0,
        'wr_addr_1': 0,
        'wr_data_1': 0,
        'rd_en_0': 0,
        'rd_addr_0': 0,
        'rd_en_1': 0,
        'rd_addr_1': 0,
      }, {}),
      Vector({
        'clk': 1,
        'reset': 1,
        'wr_en_0': 0,
        'wr_addr_0': 0,
        'wr_data_0': 0,
        'wr_en_1': 0,
        'wr_addr_1': 0,
        'wr_data_1': 0,
        'rd_en_0': 0,
        'rd_addr_0': 0,
        'rd_en_1': 0,
        'rd_addr_1': 0,
      }, {
        'rd_valid_0': 0,
        'rd_data_0': 0,
        'rd_valid_1': 0,
        'rd_data_1': 0,
      }),
      Vector({
        'clk': 0,
        'reset': 0,
        'wr_en_0': 1,
        'wr_addr_0': 1,
        'wr_data_0': 0x12,
        'wr_en_1': 1,
        'wr_addr_1': 2,
        'wr_data_1': 0x34,
        'rd_en_0': 0,
        'rd_addr_0': 0,
        'rd_en_1': 0,
        'rd_addr_1': 0,
      }, {
        'rd_valid_0': 0,
        'rd_data_0': 0,
        'rd_valid_1': 0,
        'rd_data_1': 0,
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'wr_en_0': 1,
        'wr_addr_0': 1,
        'wr_data_0': 0x12,
        'wr_en_1': 1,
        'wr_addr_1': 2,
        'wr_data_1': 0x34,
        'rd_en_0': 0,
        'rd_addr_0': 0,
        'rd_en_1': 0,
        'rd_addr_1': 0,
      }, {
        'rd_valid_0': 0,
        'rd_data_0': 0,
        'rd_valid_1': 0,
        'rd_data_1': 0,
      }),
      Vector({
        'clk': 0,
        'reset': 0,
        'wr_en_0': 0,
        'wr_addr_0': 0,
        'wr_data_0': 0,
        'wr_en_1': 0,
        'wr_addr_1': 0,
        'wr_data_1': 0,
        'rd_en_0': 1,
        'rd_addr_0': 1,
        'rd_en_1': 1,
        'rd_addr_1': 2,
      }, {
        'rd_valid_0': 0,
        'rd_data_0': 0,
        'rd_valid_1': 0,
        'rd_data_1': 0,
      }),
      Vector({
        'clk': 1,
        'reset': 0,
        'wr_en_0': 0,
        'wr_addr_0': 0,
        'wr_data_0': 0,
        'wr_en_1': 0,
        'wr_addr_1': 0,
        'wr_data_1': 0,
        'rd_en_0': 1,
        'rd_addr_0': 1,
        'rd_en_1': 1,
        'rd_addr_1': 2,
      }, {
        'rd_valid_0': 1,
        'rd_data_0': 0x12,
        'rd_valid_1': 1,
        'rd_data_1': 0x34,
      }),
    ]);
  });
}
