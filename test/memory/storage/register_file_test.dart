// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// register_file_test.dart
// Tests for register file
//
// 2025 September 3
// Author: Max Korbel <max.korbel@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

class _ReadHarness extends Module {
  _ReadHarness(RegisterFileReadUnderWrite policy) {
    final write = DataPortInterface<Logic>(8, 2)
      ..en.gets(addInput('writeEnable', Logic()))
      ..addr.gets(addInput('writeAddress', Logic(width: 2), width: 2))
      ..data.gets(addInput('writeData', Logic(width: 8), width: 8));
    final read = DataPortInterface<Logic>(8, 2)
      ..en.gets(addInput('readEnable', Logic()))
      ..addr.gets(addInput('readAddress', Logic(width: 2), width: 2));
    RegisterFile<Logic>(
      addInput('clk', Logic()),
      addInput('reset', Logic()),
      [write],
      [read],
      entryCount: 3,
      resetValue: [0xaa, 0xa0, 0x0f],
      readUnderWrite: policy,
      fourStatePolicy: RegisterFileFourStatePolicy.bitwise,
    );
    addOutput('readData', width: 8) <= read.data;
  }
}

class _PairHarness extends Module {
  _PairHarness(RegisterFileReadUnderWrite readUnderWrite,
      RegisterFileFourStatePolicy fourStatePolicy) {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final enable = addInput('enable', Logic());
    final address = addInput('address', Logic(width: 2), width: 2);
    final data = addInput('data', Logic(width: 8), width: 8);
    final reads = [
      for (final name in ['first', 'second'])
        () {
          final write = DataPortInterface<Logic>(8, 2)
            ..en.gets(enable)
            ..addr.gets(address)
            ..data.gets(data);
          final read = DataPortInterface<Logic>(8, 2)
            ..en.gets(enable)
            ..addr.gets(address);
          RegisterFile<Logic>(clk, reset, [write], [read],
              entryCount: 4,
              readUnderWrite: readUnderWrite,
              fourStatePolicy: fourStatePolicy,
              name: name);
          return read.data;
        }(),
    ];
    addOutput('readData', width: 8) <= reads.first ^ reads.last;
  }
}

void main() {
  tearDown(Simulator.reset);

  for (final policy in RegisterFileReadUnderWrite.values) {
    test('bitwise indexed reads with ${policy.name}', () async {
      final dut = _ReadHarness(policy);
      await dut.build();
      final vectors = [
        Vector({
          'clk': 0,
          'reset': 1,
          'writeEnable': 0,
          'writeAddress': 0,
          'writeData': 0,
          'readEnable': 0,
          'readAddress': 0,
        }, {
          'readData': 0
        }),
        Vector({'clk': 1}, {'readData': 0}),
        Vector({'clk': 0, 'reset': 0, 'readEnable': 1, 'readAddress': 1},
            {'readData': 0xa0}),
        Vector({'readAddress': LogicValue.ofString('0x')},
            {'readData': LogicValue.ofString('x0x0x0x0')}),
        Vector({'readAddress': LogicValue.ofString('z1')},
            {'readData': LogicValue.ofString('x0x00000')}),
        Vector({'readAddress': 3}, {'readData': 0}),
        Vector({'readAddress': 1, 'readEnable': LogicValue.x},
            {'readData': LogicValue.ofString('x0x00000')}),
        Vector({'readEnable': LogicValue.z},
            {'readData': LogicValue.ofString('x0x00000')}),
        Vector({'readEnable': 0, 'readAddress': LogicValue.ofString('xx')},
            {'readData': 0}),
        Vector({
          'readEnable': 1,
          'readAddress': 1,
          'writeEnable': 1,
          'writeAddress': 1,
          'writeData': 0x55,
        }, {
          'readData':
              policy == RegisterFileReadUnderWrite.writeFirst ? 0x55 : 0xa0
        }),
      ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      SimCompare.checkIverilogVector(dut, vectors);
    });
  }

  test('instances with different names share one definition', () async {
    for (final readUnderWrite in RegisterFileReadUnderWrite.values) {
      for (final fourStatePolicy in RegisterFileFourStatePolicy.values) {
        final dut = _PairHarness(readUnderWrite, fourStatePolicy);
        await dut.build();
        expect(
            RegExp('^module RegisterFile', multiLine: true)
                .allMatches(dut.dumpSystemVerilog()),
            hasLength(1),
            reason: '${readUnderWrite.name} ${fourStatePolicy.name}');
      }
    }
  });

  test('synthesizes indexed storage as one array', () async {
    for (final (entries, width) in [(3, 16), (4, 8)]) {
      final rf = RegisterFile<Logic>(
        Logic(),
        Logic(),
        [DataPortInterface(width, 2)],
        [DataPortInterface(width, 2)],
        entryCount: entries,
      );
      await rf.build();
      final sv = rf.dumpSystemVerilog();

      expect(
          sv,
          contains('logic [${entries - 1}:0][${width - 1}:0] '
              'storageBank;'));
      for (var index = 0; index < entries; index++) {
        expect(sv, contains('storageBank[$index]'));
      }
    }
  });

  group('rf exceptions', () {
    test('mismatch addr width', () {
      expect(
          () => RegisterFile(
                Logic(),
                Logic(),
                [DataPortInterface(32, 31)],
                [DataPortInterface(32, 32)],
              ),
          throwsA(const TypeMatcher<RohdHclException>()));
    });

    test('mismatch data width', () {
      expect(
          () => RegisterFile(
                Logic(),
                Logic(),
                [DataPortInterface(64, 32)],
                [DataPortInterface(32, 32)],
              ),
          throwsA(const TypeMatcher<RohdHclException>()));
    });

    test('required minimum ports', () {
      RegisterFile<Logic>(Logic(), Logic(), [], [DataPortInterface(32, 32)]);
      RegisterFile<Logic>(Logic(), Logic(), [DataPortInterface(32, 32)], []);

      try {
        RegisterFile<Logic>(Logic(), Logic(), [], []);
        fail('Should have failed');
      } on RohdHclException catch (_) {}
    });
  });
}
