// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// register_file_model_test.dart
// Tests for the register-file behavioral memory configuration.
//
// 2026 November 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import 'memory_model_warnings.dart';

void main() {
  tearDown(Simulator.reset);

  test('deep simultaneous uncertain writes retain pre-edge masks and snapshots',
      () async {
    final clock = Logic()..put(0);
    final reset = Logic()..put(1);
    final writes = List.generate(
        2, (_) => MaskedDataPortInterface<Logic>(8, 80, segmentWidth: 4));
    for (final write in writes) {
      write.en.put(0);
      write.addr.put(0);
      write.data.put(0);
      write.mask.put(0);
    }
    final read = DataPortInterface<Logic>(8, 80)
      ..en.put(1)
      ..addr.put(0);
    final model = MemoryModel<Logic>.registerFile(
      clock,
      reset,
      writes,
      [read],
      entryCount: 1 << 30,
      resetValue: LogicValue.ofInt(0x5a, 8),
      fourStatePolicy: RegisterFileFourStatePolicy.bitwise,
    );
    await model.build();
    await Simulator.tick();
    Future<void> pulse() async {
      clock.inject(1);
      await Simulator.tick();
      clock.inject(0);
      await Simulator.tick();
    }

    await pulse();
    reset.inject(0);
    writes[0].en.inject(1);
    writes[0].addr.inject(LogicValue.filled(80, LogicValue.x));
    writes[0].mask.inject(1);
    writes[1].en.inject(1);
    writes[1].addr.inject(LogicValue.ofString('${'0' * 79}x'));
    writes[1].mask.inject(2);
    await Simulator.tick();
    await pulse();
    for (final write in writes) {
      write.en.inject(0);
    }
    await Simulator.tick();
    final sparse = model.storage as SparseMemoryStorage;
    expect(sparse.addresses, isEmpty);
    expect(sparse.getData(LogicValue.ofInt(0, 80)),
        LogicValue.ofString('xxxx1010'));
    expect(sparse.getData(LogicValue.ofInt(2, 80)),
        LogicValue.ofString('0101xxxx'));
    final image = model.snapshot();
    expect(image.storage.entries, isEmpty);
    expect(image.storage.uncertainWrites, hasLength(1));
    sparse.setData(LogicValue.ofInt(2, 80), LogicValue.ofInt(0xc3, 8));
    model.restore(image);
    expect(sparse.getData(LogicValue.ofInt(2, 80)),
        LogicValue.ofString('0101xxxx'));
    read.addr.inject(LogicValue.filled(80, LogicValue.x));
    await Simulator.tick();
    expect(read.data.value, LogicValue.filled(8, LogicValue.x));
    reset.inject(1);
    await Simulator.tick();
    await pulse();
    expect(sparse.uncertainWrites, isEmpty);
    expect(sparse.addresses, isEmpty);
    expect(sparse.getData(LogicValue.ofInt(2, 80)), LogicValue.ofInt(0x5a, 8));
  });

  test('deep uniform reset and restore retain a sparse baseline', () async {
    final clock = Logic()..put(0);
    final reset = Logic()..put(1);
    final read = DataPortInterface<Logic>(64, 30)
      ..en.put(1)
      ..addr.put(12345);
    final model = MemoryModel<Logic>.registerFile(
      clock,
      reset,
      [],
      [read],
      entryCount: 1 << 30,
      fourStatePolicy: RegisterFileFourStatePolicy.bitwise,
    );
    await model.build();
    await Simulator.tick();
    clock.inject(1);
    await Simulator.tick();
    expect(read.data.value, LogicValue.ofInt(0, 64));
    expect(model.storage.addresses, isEmpty);
    final address = LogicValue.ofInt(12345, 30);
    model.storage.setData(address, LogicValue.ofInt(0xab, 64));
    final image = model.snapshot();
    expect(image.storage.entries, hasLength(1));
    expect(image.storage.defaultValue, LogicValue.ofInt(0, 64));
    expect(image.storage.defaultEntryCount, 1 << 30);
    clock.inject(0);
    await Simulator.tick();
    clock.inject(1);
    await Simulator.tick();
    expect(model.storage.addresses, isEmpty);
    expect(model.storage.getData(address), LogicValue.ofInt(0, 64));
    model.restore(image);
    expect(model.storage.getData(address), LogicValue.ofInt(0xab, 64));
    expect(model.storage.getData(LogicValue.ofInt(12346, 30)),
        LogicValue.ofInt(0, 64));
    expect(model.storage.addresses, hasLength(1));
    read.addr.inject(LogicValue.filled(30, LogicValue.x));
    await Simulator.tick();
    expect(read.data.value,
        LogicValue.ofInt(0xab, 64) & LogicValue.filled(64, LogicValue.x));
  });

  test('a scalar dynamic reset is sampled once as a sparse baseline', () async {
    final clock = Logic()..put(0);
    final reset = Logic()..put(1);
    final resetWord = Logic(width: 8)..put(0x5a);
    final read = DataPortInterface<Logic>(8, 20)
      ..en.put(1)
      ..addr.put(900000);
    final binding = registerFileModelFunctor(
      clk: clock,
      reset: reset,
      writePorts: [],
      readPorts: [read],
      entryCount: 1 << 20,
      readUnderWrite: RegisterFileReadUnderWrite.readFirst,
      resetValue: resetWord,
      name: 'dynamic_reset',
    );
    final model = binding.memory as MemoryModel;
    await model.build();
    await Simulator.tick();
    clock.inject(1);
    await Simulator.tick();
    expect(read.data.value, LogicValue.ofInt(0x5a, 8));
    expect(model.storage.addresses, isEmpty);
    resetWord.inject(0xa5);
    await Simulator.tick();
    expect(read.data.value, LogicValue.ofInt(0x5a, 8));
    clock.inject(0);
    await Simulator.tick();
    clock.inject(1);
    await Simulator.tick();
    expect(read.data.value, LogicValue.ofInt(0xa5, 8));
    expect(model.storage.addresses, isEmpty);
  });

  test('register-file testbench hooks reject wide out-of-range addresses', () {
    final rf = RegisterFile<Logic>(
        Logic(), Logic(), [], [DataPortInterface<Logic>(8, 80)],
        entryCount: 2);
    final low = LogicValue.ofBigInt(BigInt.one, 80);
    final outOfRange = [
      BigInt.from(2),
      BigInt.one << 63,
      (BigInt.one << 75) + BigInt.one,
      (BigInt.one << 80) - BigInt.one,
    ];
    rf
      ..setData(LogicValue.ofBigInt(BigInt.zero, 80), LogicValue.ofInt(5, 8))
      ..setData(low, LogicValue.ofInt(9, 8));
    expect(rf.getData(LogicValue.ofBigInt(BigInt.zero, 80)),
        LogicValue.ofInt(5, 8));
    expect(rf.getData(low), LogicValue.ofInt(9, 8));
    for (final value in outOfRange) {
      final address = LogicValue.ofBigInt(value, 80);
      expect(() => rf.getData(address), throwsRangeError);
      expect(
          () => rf.setData(address, LogicValue.ofInt(3, 8)), throwsRangeError);
    }
    final unknown = LogicValue.filled(80, LogicValue.x);
    expect(() => rf.getData(unknown), throwsException);
    expect(() => rf.setData(unknown, LogicValue.ofInt(3, 8)), throwsException);
    expect(rf.getData(LogicValue.ofBigInt(BigInt.zero, 80)),
        LogicValue.ofInt(5, 8));
    expect(rf.getData(low), LogicValue.ofInt(9, 8));
  });

  test('register-file configuration validates geometry and reset values', () {
    final resetValues = [
      LogicValue.ofInt(1, 8),
      LogicValue.ofInt(2, 8),
    ];
    final config =
        RegisterFileModelConfiguration(entryCount: 2, resetValues: resetValues);
    resetValues[0] = LogicValue.ofInt(3, 8);
    expect(config.resetValues.first, LogicValue.ofInt(1, 8));
    expect(
        () => RegisterFileModelConfiguration(
            entryCount: 3, resetValues: resetValues),
        throwsArgumentError);
    expect(
        () => MemoryModel<Logic>(
              Logic(),
              Logic(),
              [],
              [DataPortInterface<Logic>(8, 2)],
              registerFile: config,
            ),
        throwsArgumentError);
    expect(
        () => MemoryModel<Logic>.registerFile(
              Logic(),
              Logic(),
              [],
              [DataPortInterface<Logic>(16, 2)],
              entryCount: 2,
              resetValues: resetValues,
            ),
        throwsArgumentError);
    expect(
        () => MemoryModel<Logic>.registerFile(
              Logic(),
              Logic(),
              [],
              [MaskedDataPortInterface<Logic>(8, 2)],
            ),
        throwsArgumentError);
  });

  test('retain reset policy preserves general and register-file storage',
      () async {
    final address = LogicValue.ofInt(0, 2);
    final value = LogicValue.ofInt(0x5a, 8);

    final asyncClock = Logic()..put(0);
    final asyncReset = Logic()..put(0);
    final asyncRead = DataPortInterface<Logic>(8, 2)
      ..en.put(1)
      ..addr.put(0);
    final asyncModel = MemoryModel<Logic>(
      asyncClock,
      asyncReset,
      [],
      [asyncRead],
      resetPolicy: MemoryModelResetPolicy.retain,
    );
    await asyncModel.build();
    asyncModel.storage.setData(address, value);
    Simulator.registerAction(1, () => asyncReset.put(1));
    await Simulator.run();
    expect(asyncModel.storage.getData(address), value);
    await Simulator.reset();

    final clock = Logic()..put(0);
    final reset = Logic()..put(0);
    final read = DataPortInterface<Logic>(8, 2)
      ..en.put(1)
      ..addr.put(0);
    final model = MemoryModel<Logic>.registerFile(
      clock,
      reset,
      [],
      [read],
      entryCount: 2,
      resetValues: [
        LogicValue.ofInt(0, 8),
        LogicValue.ofInt(0, 8),
      ],
      resetPolicy: MemoryModelResetPolicy.retain,
    );
    await model.build();
    model.storage.setData(address, value);
    Simulator.registerAction(1, () {
      reset.put(1);
      clock.put(1);
    });
    await Simulator.run();
    expect(model.storage.getData(address), value);
  });

  for (final policy in [
    MemoryStorageInvalidWritePolicy.clearAll,
    MemoryStorageInvalidWritePolicy.ignore,
  ]) {
    testWithMemoryWarnings(
        'MemoryModel applies ${policy.name} invalid-write policy',
        warnings: [invalidWriteWarning, invalidWriteWarning], () async {
      final clock = Logic()..put(0);
      final reset = Logic()..put(0);
      final write = DataPortInterface<Logic>(8, 2)
        ..en.put(0)
        ..addr.put(0)
        ..data.put(0x5a);
      final read = DataPortInterface<Logic>(8, 2)
        ..en.put(0)
        ..addr.put(0);
      final model = MemoryModel<Logic>(
        clock,
        reset,
        [write],
        [read],
        invalidWritePolicy: policy,
      );
      await model.build();
      final address = LogicValue.ofInt(0, 2);
      final value = LogicValue.ofInt(0xa5, 8);
      model.storage.setData(address, value);

      Simulator.registerAction(1, () {
        write
          ..en.inject(LogicValue.x)
          ..addr.put(0);
      });
      Simulator.registerAction(2, () => clock.put(1));
      await Simulator.run();

      if (policy == MemoryStorageInvalidWritePolicy.clearAll) {
        expect(model.storage.isEmpty, isTrue);
      } else {
        expect(model.storage.getData(address), value);
      }

      await Simulator.reset();
      final syncClock = Logic()..put(0);
      final syncReset = Logic()..put(0);
      final syncWrite = DataPortInterface<Logic>(8, 1)
        ..en.put(0)
        ..addr.put(0)
        ..data.put(0);
      final syncRead = SynchronousReadDataPortInterface(8, 1)
        ..en.put(0)
        ..addr.put(0);
      final syncModel = MemoryModel<Logic>(
        syncClock,
        syncReset,
        [syncWrite],
        [syncRead],
        asyncReset: false,
        synchronousEntryCount: 1,
        synchronousReadValidity: true,
        invalidWritePolicy: policy,
      );
      await syncModel.build();
      syncModel.storage.setData(LogicValue.ofInt(0, 1), value);
      Simulator.registerAction(1, () => syncWrite.en.inject(LogicValue.x));
      Simulator.registerAction(2, () => syncClock.put(1));
      await Simulator.run();
      if (policy == MemoryStorageInvalidWritePolicy.clearAll) {
        expect(syncModel.storage.isEmpty, isTrue);
      } else {
        expect(syncModel.storage.getData(LogicValue.ofInt(0, 1)), value);
      }
    });
  }

  test('register-file commits in clock-stable phase and ignores clock glitches',
      () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(0);
    final write = DataPortInterface<Logic>(8, 1)
      ..en.put(1)
      ..addr.put(0)
      ..data.put(0x5a);
    final modelRead = DataPortInterface<Logic>(8, 1)
      ..en.put(1)
      ..addr.put(0);
    final flopRead = DataPortInterface<Logic>(8, 1)
      ..en.put(1)
      ..addr.put(0);
    final model = MemoryModel<Logic>.registerFile(
        clk, reset, [write], [modelRead],
        entryCount: 1);
    final flop =
        RegisterFile<Logic>(clk, reset, [write], [flopRead], entryCount: 1);
    await model.build();
    await flop.build();

    void expectAtClockStable(int expected) {
      unawaited(Simulator.clkStable.first.then((_) {
        Simulator.registerClkStableAction(() {
          expect(modelRead.data.value, LogicValue.ofInt(expected, 8));
          expect(modelRead.data.value, flopRead.data.value);
        });
      }));
    }

    Simulator.registerAction(1, () => reset.put(1));
    Simulator.registerAction(2, () {
      clk.put(1);
      expectAtClockStable(0);
    });
    Simulator.registerAction(3, () {
      clk.put(0);
      reset.put(0);
    });
    Simulator.registerAction(4, () {
      clk
        ..put(1)
        ..put(0);
      expectAtClockStable(0);
    });
    Simulator.registerAction(5, () {
      clk.put(1);
      expectAtClockStable(0x5a);
    });
    await Simulator.run();
  });

  test('register-file model samples data on a derived clock edge', () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(1);
    final derivedClock = Logic();
    final data = Logic(width: 8);
    Sequential(clk, reset: reset, resetValues: {
      derivedClock: 0,
      data: 0
    }, [
      derivedClock < 1,
      data < 0x5a,
    ]);
    final write = DataPortInterface<Logic>(8, 1)
      ..en.put(1)
      ..addr.put(0)
      ..data.gets(data);
    final modelRead = DataPortInterface<Logic>(8, 1)
      ..en.put(1)
      ..addr.put(0);
    final flopRead = DataPortInterface<Logic>(8, 1)
      ..en.put(1)
      ..addr.put(0);
    final model = MemoryModel<Logic>.registerFile(
        derivedClock, reset, [write], [modelRead],
        entryCount: 1);
    final flop = RegisterFile<Logic>(derivedClock, reset, [write], [flopRead],
        entryCount: 1);
    await model.build();
    await flop.build();

    Simulator.registerAction(1, () => clk.put(1));
    Simulator.registerAction(2, () {
      clk.put(0);
      reset.put(0);
    });
    Simulator.registerAction(3, () => clk.put(1));
    Simulator.registerAction(4, () {
      expect(flopRead.data.value, LogicValue.ofInt(0x5a, 8));
      expect(modelRead.data.value, flopRead.data.value);
    });
    await Simulator.run();
  });

  for (final (policy, fourStatePolicy) in [
    for (final collisionPolicy in RegisterFileReadUnderWrite.values)
      for (final fourStatePolicy in RegisterFileFourStatePolicy.values)
        (collisionPolicy, fourStatePolicy),
  ]) {
    testWithMemoryWarnings(
        'four-state transactions and snapshots match RegisterFile '
        'with ${policy.name} and ${fourStatePolicy.name}',
        warnings: fourStatePolicy == RegisterFileFourStatePolicy.pessimistic
            ? List.filled(101, invalidWriteWarning)
            : [],
        () async {
      final clk = Logic()..put(0);
      final reset = Logic()..put(0);
      final writes = List.generate(
          2,
          (_) => MaskedDataPortInterface<Logic>(16, 2)
            ..en.put(0)
            ..addr.put(0)
            ..data.put(0)
            ..mask.put(0));
      final softwareRead = DataPortInterface<Logic>(16, 2)
        ..en.put(0)
        ..addr.put(0);
      final rtlRead = DataPortInterface<Logic>(16, 2);
      rtlRead.en <= softwareRead.en;
      rtlRead.addr <= softwareRead.addr;
      final resetValues = [
        LogicValue.ofString('0001001000110100'),
        LogicValue.ofString('1010zzzz0000xxxx'),
        LogicValue.ofInt(0xabcd, 16),
      ];
      final model = MemoryModel<Logic>.registerFile(
          clk, reset, writes, [softwareRead],
          entryCount: 3,
          resetValues: resetValues,
          readUnderWrite: policy,
          fourStatePolicy: fourStatePolicy);
      final rtl = RegisterFile<Logic>(clk, reset, writes, [rtlRead],
          entryCount: 3,
          resetValue: resetValues,
          readUnderWrite: policy,
          fourStatePolicy: fourStatePolicy);
      await model.build();
      await rtl.build();

      Simulator.registerAction(1, () {
        expect(softwareRead.data.value, rtlRead.data.value,
            reason: 'Disabled read must match before the first clock');
      });
      final scenarios = [
        (
          reset: true,
          enables: ['0', '0'],
          addresses: ['00', '00'],
          masks: ['00', '00'],
          data: ['0000000000000000', '0000000000000000'],
          readEnable: '1',
          readAddress: '01',
        ),
        (
          reset: false,
          enables: ['1', '1'],
          addresses: ['00', '00'],
          masks: ['10', '01'],
          data: ['0101011000000000', '0000000011101111'],
          readEnable: '1',
          readAddress: '00',
        ),
        (
          reset: false,
          enables: ['x', '1'],
          addresses: ['0x', '01'],
          masks: ['01', '00'],
          data: ['1111111111111111', '0000000000000000'],
          readEnable: '1',
          readAddress: '01',
        ),
        (
          reset: false,
          enables: ['1', '0'],
          addresses: ['z0', '00'],
          masks: ['x1', '00'],
          data: ['11111111zzzzzzzz', '0000000000000000'],
          readEnable: 'x',
          readAddress: '00',
        ),
        (
          reset: false,
          enables: ['0', '0'],
          addresses: ['00', '00'],
          masks: ['00', '00'],
          data: ['0000000000000000', '0000000000000000'],
          readEnable: '0',
          readAddress: 'xx',
        ),
        (
          reset: false,
          enables: ['0', '0'],
          addresses: ['00', '00'],
          masks: ['00', '00'],
          data: ['0000000000000000', '0000000000000000'],
          readEnable: '1',
          readAddress: '11',
        ),
      ];
      final random = Random(1977);
      final enables = ['0', '1', 'x', 'z'];
      final addresses = ['00', '01', '10', '11', '0x', 'z0'];
      final masks = ['00', '01', '10', '11', 'x1', '1z'];
      final values = [
        '0001001000110100',
        '1010101010101010',
        '1010zzzz0000xxxx'
      ];
      for (var cycle = 0; cycle < 100; cycle++) {
        scenarios.add((
          reset: false,
          enables:
              List.generate(2, (_) => enables[random.nextInt(enables.length)]),
          addresses: List.generate(
              2, (_) => addresses[random.nextInt(addresses.length)]),
          masks: List.generate(2, (_) => masks[random.nextInt(masks.length)]),
          data: List.generate(2, (_) => values[random.nextInt(values.length)]),
          readEnable: enables[random.nextInt(enables.length)],
          readAddress: addresses[random.nextInt(addresses.length)],
        ));
      }
      late MemoryModelImage saved;
      for (final (cycle, input) in scenarios.indexed) {
        final time = 2 + cycle * 5;
        Simulator.registerAction(time, () {
          reset.put(input.reset ? 1 : 0);
          for (var port = 0; port < 2; port++) {
            writes[port]
              ..en.put(LogicValue.ofString(input.enables[port]))
              ..addr.put(LogicValue.ofString(input.addresses[port]))
              ..mask.put(LogicValue.ofString(input.masks[port]))
              ..data.put(LogicValue.ofString(input.data[port]));
          }
          softwareRead
            ..en.put(LogicValue.ofString(input.readEnable))
            ..addr.put(LogicValue.ofString(input.readAddress));
        });
        Simulator.registerAction(time + 1, () {
          if (policy == RegisterFileReadUnderWrite.writeFirst) {
            expect(softwareRead.data.value, rtlRead.data.value,
                reason: 'Pre-edge read mismatch at cycle $cycle');
          }
          clk.put(1);
        });
        Simulator.registerAction(time + 2, () {
          expect(softwareRead.data.value, rtlRead.data.value,
              reason: 'Read mismatch at cycle $cycle');
          for (var address = 0; address < 3; address++) {
            final index = LogicValue.ofInt(address, 2);
            expect(model.storage.getData(index), rtl.getData(index),
                reason: 'Word $address differs at cycle $cycle');
          }
          if (cycle == 1) {
            saved = model.snapshot();
          }
          clk.put(0);
        });
      }
      await Simulator.run();
      model.restore(saved);
      expect(model.storage.getData(LogicValue.ofInt(0, 2)),
          LogicValue.ofInt(0x12ef, 16));
      final incompatible = MemoryModel<Logic>.registerFile(
          Logic(),
          Logic(),
          List.generate(2, (_) => MaskedDataPortInterface<Logic>(16, 2)),
          [DataPortInterface<Logic>(16, 2)],
          entryCount: 2);
      expect(() => incompatible.restore(saved), throwsArgumentError);
      final otherReset = MemoryModel<Logic>.registerFile(
        Logic(),
        Logic(),
        List.generate(2, (_) => MaskedDataPortInterface<Logic>(16, 2)),
        [DataPortInterface<Logic>(16, 2)],
        entryCount: 3,
      );
      expect(() => otherReset.restore(saved), throwsArgumentError);
      final otherPolicy = MemoryModel<Logic>.registerFile(
        Logic(),
        Logic(),
        List.generate(2, (_) => MaskedDataPortInterface<Logic>(16, 2)),
        [DataPortInterface<Logic>(16, 2)],
        entryCount: 3,
        resetValues: resetValues,
        readUnderWrite: policy == RegisterFileReadUnderWrite.readFirst
            ? RegisterFileReadUnderWrite.writeFirst
            : RegisterFileReadUnderWrite.readFirst,
      );
      expect(() => otherPolicy.restore(saved), throwsArgumentError);
      final otherFourStatePolicy = MemoryModel<Logic>.registerFile(
        Logic(),
        Logic(),
        List.generate(2, (_) => MaskedDataPortInterface<Logic>(16, 2)),
        [DataPortInterface<Logic>(16, 2)],
        entryCount: 3,
        resetValues: resetValues,
        readUnderWrite: policy,
        fourStatePolicy:
            fourStatePolicy == RegisterFileFourStatePolicy.pessimistic
                ? RegisterFileFourStatePolicy.bitwise
                : RegisterFileFourStatePolicy.pessimistic,
      );
      expect(() => otherFourStatePolicy.restore(saved), throwsArgumentError);
    });
  }

  test('known writes and uncertain fallback match wide-address RTL', () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(1);
    final plain = DataPortInterface<Logic>(16, 80)
      ..en.put(0)
      ..addr.put(0)
      ..data.put(0);
    final masked = MaskedDataPortInterface<Logic>(16, 80)
      ..en.put(0)
      ..addr.put(0)
      ..data.put(0)
      ..mask.put(0);
    final resetValues = [
      LogicValue.ofInt(0x3456, 16),
      LogicValue.ofInt(0x1234, 16),
    ];
    final model = MemoryModel<Logic>.registerFile(
        clk, reset, [plain, masked], [],
        entryCount: 2,
        resetValues: resetValues,
        fourStatePolicy: RegisterFileFourStatePolicy.bitwise);
    final rtl = RegisterFile<Logic>(clk, reset, [plain, masked], [],
        entryCount: 2,
        resetValue: resetValues,
        fourStatePolicy: RegisterFileFourStatePolicy.bitwise);
    await model.build();
    await rtl.build();

    final unknownAddress = LogicValue.ofString('${'0' * 79}x');
    final outOfRange = LogicValue.ofBigInt((BigInt.one << 75) + BigInt.one, 80);
    final scenarios = [
      (1, LogicValue.ofInt(1, 80), 0x5678, 1, 1, 0x9abc, '01'),
      (0, unknownAddress, 0, 0, 0, 0, '00'),
      (1, outOfRange, 0xffff, 0, 0, 0, '00'),
      (1, LogicValue.ofInt(0, 80), 0xaaaa, 1, 1, 0x9a55, 'x1'),
      (1, unknownAddress, 0xffff, 0, 0, 0, '00'),
    ];
    Simulator.registerAction(1, () => clk.put(1));
    Simulator.registerAction(2, () {
      clk.put(0);
      reset.put(0);
    });
    for (final (
          cycle,
          (enable, address, data, maskEnable, maskAddress, maskData, mask)
        ) in scenarios.indexed) {
      final time = 3 + cycle * 4;
      Simulator.registerAction(time, () {
        plain
          ..en.put(enable)
          ..addr.put(address)
          ..data.put(data);
        masked
          ..en.put(maskEnable)
          ..addr.put(maskAddress)
          ..data.put(maskData)
          ..mask.put(LogicValue.ofString(mask));
      });
      Simulator.registerAction(time + 1, () => clk.put(1));
      Simulator.registerAction(time + 2, () {
        for (var index = 0; index < 2; index++) {
          final address = LogicValue.ofInt(index, 80);
          expect(model.storage.getData(address), rtl.getData(address),
              reason: 'cycle $cycle, address $index');
        }
        if (cycle <= 2) {
          expect(model.storage.getData(LogicValue.ofInt(1, 80)),
              LogicValue.ofInt(0x12bc, 16));
        } else if (cycle == 3) {
          expect(model.storage.getData(LogicValue.ofInt(1, 80)),
              LogicValue.ofString('x001x01001010101'));
        } else {
          expect(model.storage.getData(LogicValue.ofInt(1, 80)),
              LogicValue.filled(16, LogicValue.x));
        }
      });
      Simulator.registerAction(time + 3, () => clk.put(0));
    }
    await Simulator.run();
  });

  test('model functor validates reset values', () {
    MemoryModel build(Object? resetValue) => registerFileModelFunctor(
          clk: Logic(),
          reset: Logic(),
          writePorts: [DataPortInterface<Logic>(8, 2)],
          readPorts: [DataPortInterface<Logic>(8, 2)],
          entryCount: 3,
          readUnderWrite: RegisterFileReadUnderWrite.writeFirst,
          resetValue: resetValue,
          name: 'model',
        ).memory as MemoryModel;
    expect(build({1: 7}).registerFile!.resetValues, [
      LogicValue.ofInt(0, 8),
      LogicValue.ofInt(7, 8),
      LogicValue.ofInt(0, 8)
    ]);
    expect(build([1, null, 3]).registerFile!.resetValues, [
      LogicValue.ofInt(1, 8),
      LogicValue.ofInt(0, 8),
      LogicValue.ofInt(3, 8)
    ]);
    expect(() => build(Logic(width: 7)), throwsArgumentError);
    expect(() => build([0, Logic(width: 7), 0]), throwsArgumentError);
    expect(() => build({3: 1}), throwsArgumentError);
    expect(() => build([1, 2]), throwsArgumentError);
  });

  for (final commonReset in [false, true]) {
    test('dynamic ${commonReset ? 'common' : 'per-entry'} reset matches flops',
        () async {
      final clk = Logic()..put(0);
      final reset = Logic()..put(0);
      final reset0 = Logic(width: 8)..put(0x12);
      final reset1 = Logic(width: 8)..put(0x34);
      final values = commonReset ? reset0 : {0: reset0, 1: reset1};
      final write = DataPortInterface<Logic>(8, 1)
        ..en.put(0)
        ..addr.put(0)
        ..data.put(0);
      final modelRead = DataPortInterface<Logic>(8, 1)
        ..en.put(1)
        ..addr.put(0);
      final flopRead = DataPortInterface<Logic>(8, 1)
        ..en.put(1)
        ..addr.put(0);
      final model = registerFileModelFunctor(
        clk: clk,
        reset: reset,
        writePorts: [write],
        readPorts: [modelRead],
        entryCount: 2,
        readUnderWrite: RegisterFileReadUnderWrite.readFirst,
        resetValue: values,
        name: 'model',
      ).memory as MemoryModel;
      final flop = RegisterFile<Logic>(clk, reset, [write], [flopRead],
          entryCount: 2, resetValue: values);
      await model.build();
      await flop.build();
      final resetPort = commonReset ? 'resetValue' : 'resetValue_0';
      expect(model.generateSystemC(className: 'DynamicReset'),
          contains(resetPort));
      expect(model.description.inputPorts[resetPort], 8);
      if (!commonReset) {
        expect(model.description.inputPorts['resetValue_1'], 8);
      }
      final staticModel = registerFileModelFunctor(
        clk: clk,
        reset: reset,
        writePorts: [write],
        readPorts: [DataPortInterface<Logic>(8, 1)],
        entryCount: 2,
        readUnderWrite: RegisterFileReadUnderWrite.readFirst,
        name: 'static_model',
      ).memory as MemoryModel;
      await staticModel.build();
      expect(() => staticModel.restore(model.snapshot()), throwsArgumentError);

      for (var cycle = 0; cycle < 6; cycle++) {
        final time = cycle * 5 + 1;
        Simulator.registerAction(time, () {
          reset.put(cycle == 0 || cycle == 3 ? 1 : 0);
          reset0.put(cycle < 3 ? 0x12 : LogicValue.ofString('10xz0011'));
          reset1.put(cycle < 3 ? 0x34 : 0xa5);
          modelRead.addr.put(cycle.isOdd ? 1 : 0);
          flopRead.addr.put(cycle.isOdd ? 1 : 0);
        });
        Simulator.registerAction(time + 1, () => clk.put(1));
        Simulator.registerAction(time + 2, () {
          expect(modelRead.data.value, flopRead.data.value,
              reason: 'cycle $cycle');
        });
        Simulator.registerAction(time + 3, () => clk.put(0));
      }
      await Simulator.run();
    });
  }

  test('write-first reads track reset and preserve high-impedance state',
      () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(1);
    final write = DataPortInterface<Logic>(8, 1)
      ..en.put(1)
      ..addr.put(0)
      ..data.put(0x55);
    final read = DataPortInterface<Logic>(8, 1)
      ..en.put(1)
      ..addr.put(0);
    final rtlRead = DataPortInterface<Logic>(8, 1);
    rtlRead.en <= read.en;
    rtlRead.addr <= read.addr;
    final model = MemoryModel<Logic>.registerFile(clk, reset, [write], [read],
        entryCount: 1,
        resetValues: [LogicValue.ofString('10zz0011')],
        fourStatePolicy: RegisterFileFourStatePolicy.bitwise,
        readUnderWrite: RegisterFileReadUnderWrite.writeFirst);
    final rtl = RegisterFile<Logic>(clk, reset, [write], [rtlRead],
        entryCount: 1,
        resetValue: [LogicValue.ofString('10zz0011')],
        fourStatePolicy: RegisterFileFourStatePolicy.bitwise,
        readUnderWrite: RegisterFileReadUnderWrite.writeFirst);
    await model.build();
    await rtl.build();
    Simulator.registerAction(2, () => clk.put(1));
    Simulator.registerAction(3, () {
      expect(read.data.value, rtlRead.data.value);
      expect(read.data.value, LogicValue.ofString('10zz0011'));
      final saved = model.snapshot();
      model.restore(saved);
      expect(model.storage.getData(LogicValue.ofInt(0, 1)),
          LogicValue.ofString('10zz0011'));
      clk.put(0);
      reset.put(0);
    });
    Simulator.registerAction(4, () {
      expect(read.data.value, LogicValue.ofInt(0x55, 8));
      expect(read.data.value, rtlRead.data.value);
      reset.put(LogicValue.x);
    });
    Simulator.registerAction(5, () {
      expect(read.data.value, rtlRead.data.value);
      clk.put(1);
    });
    Simulator.registerAction(6, () {
      expect(read.data.value, rtlRead.data.value);
      expect(model.storage.getData(LogicValue.ofInt(0, 1)),
          rtl.getData(LogicValue.ofInt(0, 1)));
    });
    await Simulator.run();
  });
}
