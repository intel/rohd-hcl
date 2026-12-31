// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_ram_model_test.dart
// Tests for the contract-following synchronous RAM simulation model.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/test/icarus_test_utils.dart';
import 'package:test/test.dart';

import '../backend_miter_utils.dart';
import '../models/memory_model_warnings.dart';

/// Drives one write and one read port of a [SynchronousRamModel].
class _Bench {
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic(name: 'reset');
  late final DataPortInterface write;
  late final SynchronousReadDataPortInterface read;

  _Bench({
    required SynchronousRamReadUnderWrite readUnderWrite,
    SynchronousMemoryResetBehavior storageReset =
        SynchronousMemoryResetBehavior.none,
    int entryCount = 8,
    int readLatency = 1,
    bool masked = true,
  }) {
    write = masked ? MaskedDataPortInterface(16, 3) : DataPortInterface(16, 3);
    read = SynchronousReadDataPortInterface(16, 3);
    SynchronousRamModel(clk, reset, [write], [read],
        entryCount: entryCount,
        readLatency: readLatency,
        readUnderWrite: readUnderWrite,
        storageReset: storageReset);
  }

  Future<void> applyReset() async {
    reset.inject(1);
    await step();
    await step();
    reset.inject(0);
  }

  Future<void> start() async {
    Simulator.setMaxSimTime(4000);
    unawaited(Simulator.run());
    await applyReset();
  }

  /// Advances one cycle with the given accesses and returns the read data.
  Future<LogicValue> step(
      {int? writeAddr, int writeData = 0, int mask = 3, int? readAddr}) async {
    write.en.inject(writeAddr == null ? 0 : 1);
    write.addr.inject(writeAddr ?? 0);
    write.data.inject(writeData);
    final port = write;
    if (port is MaskedDataPortInterface) {
      port.mask.inject(mask);
    }
    read.en.inject(readAddr == null ? 0 : 1);
    read.addr.inject(readAddr ?? 0);
    await clk.nextNegedge;
    return read.data.value;
  }
}

/// A model whose stimulus and observed ports use the model's port names.
class _ModelDevice extends MiterDevice {
  late final SynchronousRamModel model;

  _ModelDevice(SynchronousRamReadUnderWrite readUnderWrite,
      SynchronousMemoryResetBehavior storageReset,
      {int readLatency = 1, int entryCount = 6})
      : super('ram_model_${readUnderWrite.name}_${storageReset.name}'
            '_l${readLatency}_d$entryCount') {
    final write = MaskedDataPortInterface(8, 3, segmentWidth: 4)
      ..en.gets(stimulate('wr_en_0', 1))
      ..addr.gets(stimulate('wr_addr_0', 3))
      ..data.gets(stimulate('wr_data_0', 8))
      ..mask.gets(stimulate('wr_mask_0', 2));
    final read = SynchronousReadDataPortInterface(8, 3)
      ..en.gets(stimulate('rd_en_0', 1))
      ..addr.gets(stimulate('rd_addr_0', 3));
    model = SynchronousRamModel(clk, reset, [write], [read],
        entryCount: entryCount,
        readLatency: readLatency,
        readUnderWrite: readUnderWrite,
        storageReset: storageReset);
    observe('rd_data_0', read.data);
    observe('rd_valid_0', read.valid);
  }
}

class _ModelPair extends Module {
  _ModelPair() {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final enable = addInput('enable', Logic());
    final address = addInput('address', Logic(width: 3), width: 3);
    final data = addInput('data', Logic(width: 16), width: 16);
    final reads = [
      for (final name in ['first', 'second'])
        () {
          final write = DataPortInterface(16, 3)
            ..en.gets(enable)
            ..addr.gets(address)
            ..data.gets(data);
          final read = SynchronousReadDataPortInterface(16, 3)
            ..en.gets(enable)
            ..addr.gets(address);
          SynchronousRamModel(clk, reset, [write], [read],
              entryCount: 8, name: name);
          return read.data;
        }(),
    ];
    addOutput('readData', width: 16) <= reads.first ^ reads.last;
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  final unknown = LogicValue.filled(16, LogicValue.x);

  test('instances with different names share one definition', () async {
    final pair = _ModelPair();
    await pair.build();
    expect(
        RegExp('^module SynchronousRamModel', multiLine: true)
            .allMatches(pair.dumpSystemVerilog()),
        hasLength(1));
  });

  test('bits are unknown until written and survive reset', () async {
    final bench =
        _Bench(readUnderWrite: SynchronousRamReadUnderWrite.readFirst);
    await bench.start();

    expect(await bench.step(readAddr: 3), unknown);
    expect(bench.read.valid.value.toBool(), isTrue);

    await bench.step(writeAddr: 3, writeData: 0xabcd, mask: 1);
    expect(
        await bench.step(readAddr: 3),
        [LogicValue.filled(8, LogicValue.x), LogicValue.ofInt(0xcd, 8)]
            .concat());

    await bench.step(writeAddr: 3, writeData: 0x12ff, mask: 2);
    expect((await bench.step(readAddr: 3)).toInt(), 0x12cd);

    await bench.applyReset();
    expect((await bench.step(readAddr: 3)).toInt(), 0x12cd);
    expect(await bench.step(readAddr: 4), unknown);
    await Simulator.endSimulation();
  });

  test('clear-to-zero storage reads zero after reset', () async {
    final bench = _Bench(
        readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
        storageReset: SynchronousMemoryResetBehavior.clearToZero);
    await bench.start();
    expect((await bench.step(readAddr: 3)).toInt(), 0);
    await bench.step(writeAddr: 3, writeData: 0xabcd);
    expect((await bench.step(readAddr: 3)).toInt(), 0xabcd);
    await bench.applyReset();
    expect((await bench.step(readAddr: 3)).toInt(), 0);
    await Simulator.endSimulation();
  });

  group('same-address read and write', () {
    Future<LogicValue> collide(SynchronousRamReadUnderWrite policy,
        {int mask = 3}) async {
      final bench = _Bench(readUnderWrite: policy);
      await bench.start();
      await bench.step(writeAddr: 5, writeData: 0x1111);
      await bench.step(writeAddr: 6, writeData: 0x6666);
      expect((await bench.step(readAddr: 6)).toInt(), 0x6666);
      final data = await bench.step(
          writeAddr: 5, writeData: 0x2222, mask: mask, readAddr: 5);
      expect(bench.read.valid.value.toBool(), isTrue);
      // The write commits under every policy.
      final expected = mask == 3 ? 0x2222 : 0x1122;
      expect((await bench.step(readAddr: 5)).toInt(), expected);
      await Simulator.endSimulation();
      return data;
    }

    test('read-first returns the old word', () async {
      expect((await collide(SynchronousRamReadUnderWrite.readFirst)).toInt(),
          0x1111);
    });

    test('write-first returns the new word', () async {
      expect((await collide(SynchronousRamReadUnderWrite.writeFirst)).toInt(),
          0x2222);
    });

    test('undefined returns X for a whole-word write', () async {
      expect(await collide(SynchronousRamReadUnderWrite.undefined), unknown);
    });

    test('undefined returns X in the written bits only', () async {
      expect(
          await collide(SynchronousRamReadUnderWrite.undefined, mask: 1),
          [LogicValue.ofInt(0x11, 8), LogicValue.filled(8, LogicValue.x)]
              .concat());
    });

    test('no-change repeats the previous read data', () async {
      expect((await collide(SynchronousRamReadUnderWrite.noChange)).toInt(),
          0x6666);
    });

    test('a different address is not a collision', () async {
      final bench =
          _Bench(readUnderWrite: SynchronousRamReadUnderWrite.undefined);
      await bench.start();
      await bench.step(writeAddr: 5, writeData: 0x1111);
      expect(
          (await bench.step(writeAddr: 4, writeData: 0x2222, readAddr: 5))
              .toInt(),
          0x1111);
      await Simulator.endSimulation();
    });
  });

  test('collision behavior is aligned with a longer read latency', () async {
    final bench = _Bench(
        readUnderWrite: SynchronousRamReadUnderWrite.undefined, readLatency: 3);
    await bench.start();
    await bench.step(writeAddr: 1, writeData: 0x1111);
    await bench.step(writeAddr: 2, writeData: 0x2222);
    // Cycle 0 collides at address 1, cycle 1 reads address 2 cleanly.
    await bench.step(writeAddr: 1, writeData: 0x3333, readAddr: 1);
    await bench.step(readAddr: 2);
    expect(bench.read.valid.value.toBool(), isFalse);
    expect(await bench.step(), unknown);
    expect(bench.read.valid.value.toBool(), isTrue);
    expect((await bench.step()).toInt(), 0x2222);
    expect(bench.read.valid.value.toBool(), isTrue);
    await bench.step();
    expect(bench.read.valid.value.toBool(), isFalse);
    await Simulator.endSimulation();
  });

  test('an access above the entry count reads X and does not write', () async {
    final bench = _Bench(
        readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
        storageReset: SynchronousMemoryResetBehavior.clearToZero,
        entryCount: 6,
        masked: false);
    await bench.start();
    await bench.step(writeAddr: 5, writeData: 0x5555);
    await bench.step(writeAddr: 6, writeData: 0x6666);
    expect(await bench.step(readAddr: 6), unknown);
    expect(bench.read.valid.value.toBool(), isTrue);
    expect((await bench.step(readAddr: 5)).toInt(), 0x5555);
    await Simulator.endSimulation();
  });

  test('rejects geometry and write latency it cannot model', () {
    SynchronousRamModel build({int entryCount = 8, int writeLatency = 0}) =>
        SynchronousRamModel(Logic(), Logic(), [DataPortInterface(8, 3)],
            [SynchronousReadDataPortInterface(8, 3)],
            entryCount: entryCount, writeLatency: writeLatency);
    expect(() => build(entryCount: 9), throwsArgumentError);
    expect(() => build(entryCount: 0), throwsArgumentError);
    expect(() => build(writeLatency: 1), throwsArgumentError);
    expect(build().readUnderWrite, SynchronousRamReadUnderWrite.readFirst);
  });

  group('Verilog and four-state SystemC match Dart, including X', () {
    for (final (policy, storageReset, readLatency) in [
      (
        SynchronousRamReadUnderWrite.readFirst,
        SynchronousMemoryResetBehavior.none,
        1
      ),
      (
        SynchronousRamReadUnderWrite.undefined,
        SynchronousMemoryResetBehavior.none,
        2
      ),
      (
        SynchronousRamReadUnderWrite.noChange,
        SynchronousMemoryResetBehavior.clearToZero,
        1
      ),
      (
        SynchronousRamReadUnderWrite.writeFirst,
        SynchronousMemoryResetBehavior.clearToZero,
        2
      ),
      (
        SynchronousRamReadUnderWrite.noChange,
        SynchronousMemoryResetBehavior.none,
        3
      ),
    ]) {
      test('${policy.name}, reset ${storageReset.name}, latency $readLatency',
          () async {
        final device =
            _ModelDevice(policy, storageReset, readLatency: readLatency);
        await device.build();
        final vectors = await goldenMiterVectors(
            device, randomMiterSteps(device, cycles: 120));
        final values = vectors
            .expand((vector) => vector.expectedOutputValues.values)
            .toList();
        expect(values.whereType<int>().any((value) => value > 1), isTrue,
            reason: 'The stimulus must read stored data.');
        expect(values.whereType<LogicValue>(), isNotEmpty,
            reason: 'The stimulus must produce unknown data.');
        await checkPackedIcarusVectors(device, vectors);
        await checkFourStateModelSystemC(device.model.description,
            device.model.generateSystemC(className: 'Dut'), vectors);
      });
    }
  });

  group('unknown inputs match in Dart, Verilog and four-state SystemC', () {
    // Replaces random bits of the named inputs with X or Z on some steps.
    List<Map<String, Object>> withUnknowns(
        _ModelDevice device, Set<String> names,
        {int seed = 5}) {
      final random = Random(seed);
      return [
        for (final (index, step)
            in randomMiterSteps(device, cycles: 160).indexed)
          {
            for (final input in step.entries)
              input.key: index >= 4 &&
                      names.contains(input.key) &&
                      random.nextInt(5) == 0
                  ? [
                      for (var bit = 0;
                          bit < device.input(input.key).width;
                          bit++)
                        switch (random.nextInt(4)) {
                          0 => LogicValue.x,
                          1 => LogicValue.z,
                          _ =>
                            LogicValue.of((input.value >> bit) & 1, width: 1),
                        },
                    ].rconcat()
                  : input.value,
          },
      ];
    }

    const policies = [
      (
        SynchronousRamReadUnderWrite.readFirst,
        SynchronousMemoryResetBehavior.none,
        1
      ),
      (
        SynchronousRamReadUnderWrite.undefined,
        SynchronousMemoryResetBehavior.clearToZero,
        2
      ),
      (
        SynchronousRamReadUnderWrite.noChange,
        SynchronousMemoryResetBehavior.none,
        1
      ),
      (
        SynchronousRamReadUnderWrite.writeFirst,
        SynchronousMemoryResetBehavior.clearToZero,
        1
      ),
    ];
    for (final (label, names, warningCount) in [
      ('write data', {'wr_data_0'}, 0),
      ('write mask', {'wr_mask_0'}, 0),
      ('enables', {'wr_en_0', 'rd_en_0'}, 0),
      ('addresses', {'wr_addr_0', 'rd_addr_0'}, 20),
      ('reset', {'reset'}, 0),
      (
        'every input',
        {
          'reset',
          'wr_en_0',
          'wr_addr_0',
          'wr_data_0',
          'wr_mask_0',
          'rd_en_0',
          'rd_addr_0'
        },
        16,
      ),
    ]) {
      for (final (policy, storageReset, readLatency) in policies) {
        testWithMemoryWarnings(
            '$label: ${policy.name}, reset ${storageReset.name}',
            warnings: List.filled(warningCount, invalidWriteWarning), () async {
          final device =
              _ModelDevice(policy, storageReset, readLatency: readLatency);
          await device.build();
          final vectors =
              await goldenMiterVectors(device, withUnknowns(device, names));
          await checkPackedIcarusVectors(device, vectors);
          await checkFourStateModelSystemC(device.model.description,
              device.model.generateSystemC(className: 'Dut'), vectors);
        });
      }
    }
  });

  test('a two-state SystemC hierarchy uses the model as a leaf', () async {
    // Every address is used and storage is cleared, so valid data is known.
    final device = _ModelDevice(SynchronousRamReadUnderWrite.noChange,
        SynchronousMemoryResetBehavior.clearToZero,
        entryCount: 8);
    await device.build();
    final vectors =
        await goldenMiterVectors(device, randomMiterSteps(device, cycles: 120),
            select: (step, outputs) => {
                  'rd_valid_0': outputs['rd_valid_0']!.isValid
                      ? outputs['rd_valid_0']!.toInt()
                      : outputs['rd_valid_0']!,
                  if (outputs['rd_valid_0'] == LogicValue.one)
                    'rd_data_0': outputs['rd_data_0']!.toInt(),
                });
    expect(
        vectors.any(
            (vector) => (vector.expectedOutputValues['rd_data_0'] ?? 0) != 0),
        isTrue,
        reason: 'The stimulus must read stored data.');
    await checkMiterSystemC(device, vectors,
        select: (module) => module is SynchronousRamModel);
  });

  test('SystemC export validates its class name and geometry', () {
    final model = SynchronousRamModel(Logic(), Logic(),
        [DataPortInterface(8, 3)], [SynchronousReadDataPortInterface(8, 3)],
        entryCount: 6);
    expect(model.componentModel, same(model));
    expect(model.description.kind, 'synchronousRam');
    expect(model.description.inputPorts.keys, [
      'clk',
      'reset',
      'wr_en_0',
      'wr_addr_0',
      'wr_data_0',
      'rd_en_0',
      'rd_addr_0'
    ]);
    expect(model.description.outputPorts, {'rd_data_0': 8, 'rd_valid_0': 1});
    expect(() => model.generateSystemC(className: '1bad'), throwsArgumentError);
    expect(
        () => SynchronousRamModelDescription(
            addrWidth: 3,
            dataWidth: 8,
            entryCount: 9,
            readLatency: 1,
            readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
            storageReset: SynchronousMemoryResetBehavior.none,
            writeMaskSegmentWidths: [null],
            readPortCount: 1,
            storage: model.description.storage),
        throwsArgumentError);
  });
}
