// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// sparse_memory_storage_test.dart
// Tests for sparse memory storage
//
// 2023 June 12
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/models/memory/memory_storage_state.dart';
import 'package:rohd_hcl/src/models/sparse_memory_storage.dart';
import 'package:test/test.dart';

void main() {
  test('invalid simultaneous image restores preserve existing storage', () {
    final storage = SparseMemoryStorage(addrWidth: 4, dataWidth: 4)
      ..resetToDefault(entryCount: 12, value: LogicValue.ofInt(7, 4))
      ..setData(LogicValue.ofInt(2, 4), LogicValue.ofInt(9, 4));
    final word = LogicValue.ofInt(0, 4);
    final image = MemoryStorageImage({},
        defaultValue: LogicValue.ofInt(0, 4),
        defaultEntryCount: 12,
        symbolicAddressMappingId: 'identity',
        uncertainWrites: [
          SimultaneousMemoryWrite(
              addrWidth: 4,
              entryCount: 12,
              fallback: word,
              writes: [
                MemoryWriteTransform(LogicValue.ofString('0xxx'),
                    zero: LogicValue.ofInt(0, 3),
                    one: word,
                    unknown: word,
                    highImpedance: word)
              ])
        ]);
    expect(() => MemoryStorageState(storage).load(image, replace: true),
        throwsArgumentError);
    expect(storage.getData(LogicValue.ofInt(2, 4)), LogicValue.ofInt(9, 4));
    expect(storage.getData(LogicValue.ofInt(3, 4)), LogicValue.ofInt(7, 4));
  });

  test('simultaneous symbolic regions exclude overrides and restore history',
      () {
    final fallback = LogicValue.ofInt(15, 4);
    SparseMemoryStorage makeStorage() => SparseMemoryStorage(
        addrWidth: 4,
        dataWidth: 4,
        preserveHighImpedance: true,
        onInvalidWrite: () {},
        onInvalidRead: (_, __) => fallback);
    final storage = makeStorage()
      ..setData(LogicValue.ofInt(5, 4), LogicValue.ofInt(0, 4))
      ..writeUncertainAddress(
          LogicValue.ofString('xx01'), LogicValue.ofInt(1, 4))
      ..writeSimultaneous(SimultaneousMemoryWrite(
          addrWidth: 4,
          entryCount: 12,
          fallback: fallback,
          writes: [
            MemoryWriteTransform(LogicValue.ofString('0xxx'),
                zero: LogicValue.ofInt(0, 4),
                one: LogicValue.ofInt(15, 4),
                unknown: LogicValue.ofInt(0, 4),
                highImpedance: LogicValue.ofInt(10, 4))
          ]));
    expect(storage.getData(LogicValue.ofInt(1, 4)), LogicValue.ofInt(14, 4));
    expect(
        storage
            .implicitWordRegions(
                pattern: LogicValue.ofInt(1, 4),
                entryCount: 12,
                fallback: LogicValue.ofInt(0, 4))
            .single
            .value,
        LogicValue.ofInt(14, 4));
    final regions = storage
        .implicitWordRegions(
            pattern: LogicValue.filled(4, LogicValue.x),
            entryCount: 12,
            fallback: fallback)
        .toList();
    expect(regions.fold<int>(0, (sum, region) => sum + region.count), 11);
    final restored = makeStorage();
    MemoryStorageState(restored, preserveHighImpedance: true).load(
        MemoryStorageState(storage, preserveHighImpedance: true).snapshot(),
        replace: true);
    for (var index = 0; index < 12; index++) {
      final address = LogicValue.ofInt(index, 4);
      bool matches(LogicValue pattern) => List.generate(4, (bit) => bit).every(
          (bit) => !pattern[bit].isValid || pattern[bit] == address[bit]);
      final selected = regions.where((region) => matches(region.pattern));
      expect(selected, hasLength(index == 5 ? 0 : 1));
      if (index != 5) {
        expect(selected.single.value, storage.readData(address));
      }
      expect(restored.readData(address), storage.readData(address));
    }
    expect(restored.addresses, hasLength(1));
  });

  test('implicit regions preserve finite reset baseline bounds', () {
    final storage = SparseMemoryStorage(addrWidth: 4, dataWidth: 4)
      ..resetToDefault(entryCount: 3, value: LogicValue.ofInt(7, 4));
    final regions = storage.implicitWordRegions(
        pattern: LogicValue.filled(4, LogicValue.x),
        entryCount: 12,
        fallback: LogicValue.ofInt(0, 4));
    expect(
        regions
            .where((region) => region.value == LogicValue.ofInt(7, 4))
            .fold<int>(0, (sum, region) => sum + region.count),
        3);
    expect(
        regions
            .where((region) => region.value == LogicValue.ofInt(0, 4))
            .fold<int>(0, (sum, region) => sum + region.count),
        9);
  });

  test('explicit memory-file dumps preserve implicit reset words', () {
    final storage = SparseMemoryStorage(addrWidth: 4, dataWidth: 8)
      ..resetToDefault(entryCount: 3, value: LogicValue.ofInt(7, 8))
      ..setData(LogicValue.ofInt(1, 4), LogicValue.ofInt(9, 8));
    final loaded = SparseMemoryStorage(addrWidth: 4, dataWidth: 8)
      ..loadMemString(storage.dumpMemString());
    expect(loaded.getData(LogicValue.ofInt(0, 4)), LogicValue.ofInt(7, 8));
    expect(loaded.getData(LogicValue.ofInt(1, 4)), LogicValue.ofInt(9, 8));
    expect(loaded.getData(LogicValue.ofInt(2, 4)), LogicValue.ofInt(7, 8));
    expect(storage.addresses, hasLength(1));
  });

  test('sparse baselines survive symbolic snapshots without allocating holes',
      () {
    final storage =
        SparseMemoryStorage(addrWidth: 4, dataWidth: 8, onInvalidWrite: () {})
          ..resetToDefault(entryCount: 12, value: LogicValue.ofInt(0, 8))
          ..setData(LogicValue.ofInt(1, 4), LogicValue.ofInt(0xf0, 8))
          ..writeUncertainAddress(
              LogicValue.ofString('0xx1'), LogicValue.ofInt(0x0f, 8));
    final state = MemoryStorageState(storage);
    final image = state.snapshot();
    expect(image.entries, hasLength(1));
    final restored = SparseMemoryStorage(addrWidth: 4, dataWidth: 8);
    MemoryStorageState(restored).load(image, replace: true);
    expect(restored.addresses, hasLength(1));
    expect(restored.getData(LogicValue.ofInt(1, 4)),
        LogicValue.ofString('1111xxxx'));
    expect(restored.getData(LogicValue.ofInt(3, 4)),
        LogicValue.ofString('0000xxxx'));
    expect(restored.readData(LogicValue.ofInt(3, 4)),
        LogicValue.ofString('0000xxxx'));
    expect(restored.getData(LogicValue.ofInt(2, 4)), LogicValue.ofInt(0, 8));
    expect(restored.getData(LogicValue.ofInt(12, 4)), isNull);
    MemoryStorageState(restored).load(MemoryStorageImage({}), replace: true);
    expect(restored.getData(LogicValue.ofInt(2, 4)), isNull);
  });

  test('invalid symbolic baseline restores leave existing storage intact', () {
    final storage = SparseMemoryStorage(addrWidth: 4, dataWidth: 8)
      ..setData(LogicValue.ofInt(1, 4), LogicValue.ofInt(0x5a, 8));
    final image = MemoryStorageImage({},
        defaultValue: LogicValue.ofInt(0, 8),
        defaultEntryCount: 12,
        symbolicAddressMappingId: 'identity',
        uncertainWrites: [
          UncertainMemoryWrite(
              address: LogicValue.ofString('xxx'),
              affectedBits: LogicValue.ofInt(0xff, 8))
        ]);
    expect(() => MemoryStorageState(storage).load(image, replace: true),
        throwsArgumentError);
    expect(storage.getData(LogicValue.ofInt(1, 4)), LogicValue.ofInt(0x5a, 8));
    expect(storage.defaultValue, isNull);
  });

  test('memory files preserve wide addresses and unaligned data', () {
    final high = (BigInt.one << 75) + BigInt.from(4);
    final storage = SparseMemoryStorage(addrWidth: 80, dataWidth: 32)
      ..loadMemString('@4\n01 02 03 04\n'
          '@${(high + BigInt.one).toRadixString(16)}\naa bb cc dd ee ff');
    final state = MemoryStorageState(storage);
    expect(
        state.peekBigInt(BigInt.from(4))!.toBigInt(), BigInt.from(0x04030201));
    expect(state.peekBigInt(high)!.toBigInt(), BigInt.from(0xccbbaa00));
    expect(state.peekBigInt(high + BigInt.from(4))!.toBigInt(),
        BigInt.from(0x00ffeedd));
    final dumped = storage.dumpMemString();
    expect(dumped, contains('@${high.toRadixString(16)}'));
    final restored = MemoryStorageState(
        SparseMemoryStorage(addrWidth: 80, dataWidth: 32)
          ..loadMemString(dumped));
    expect(restored.snapshot().entries, state.snapshot().entries);
  });

  group('sparse memory storage', () {
    test('can load a simple file (legacy)', () {
      final hex = File('test/models/fixtures/example1.hex').readAsStringSync();
      final storage = SparseMemoryStorage(addrWidth: 32, dataWidth: 32)
        ..loadMemString(hex);

      expect(storage.getData(LogicValue.ofInt(0x8000000c, 32))!.toInt(),
          equals(0x1ff50513));
    });

    test('deprecated loadMemHex alias remains supported', () {
      const hex = '@1000\n12 34 56 78';
      final storage = SparseMemoryStorage(addrWidth: 32, dataWidth: 32)
        // Preserve coverage for an API deprecated after v0.2.1.
        // ignore: deprecated_member_use_from_same_package
        ..loadMemHex(hex);

      expect(storage.getData(LogicValue.ofInt(0x1000, 32))!.toInt(),
          equals(0x78563412));
    });

    test('can load, dump, and reload a simple file', () {
      final hex = File('test/models/fixtures/example1.hex').readAsStringSync();
      final storage = SparseMemoryStorage(addrWidth: 32, dataWidth: 32)
        ..loadMemString(hex);

      expect(storage.getData(LogicValue.ofInt(0x8000000c, 32))!.toInt(),
          equals(0x1ff50513));

      final dumped = storage.dumpMemString();

      final storage2 = SparseMemoryStorage(addrWidth: 32, dataWidth: 32)
        ..loadMemString(dumped);

      expect(storage2.getData(LogicValue.ofInt(0x8000000c, 32))!.toInt(),
          equals(0x1ff50513));
    });

    test('double load', () {
      const hex = '''
@1000
12 34 56 78
''';
      final storage = SparseMemoryStorage(addrWidth: 32, dataWidth: 32)
        ..loadMemString(hex)
        ..loadMemString(hex);

      const expected = 0x78563412;

      final addr = LogicValue.ofInt(0x1000, 32);
      final expectedData = LogicValue.ofInt(expected, 32);

      expect(
        storage.getData(addr)!.toInt(),
        equals(expectedData.toInt()),
        reason: 'Data at address $addr '
            'should be $expectedData but was '
            '${storage.getData(addr)!}',
      );
    });

    test('example simple memory load with double load', () {
      const hex = '''
@80000000
6F 00 80 04 73 2F 20 34 25 0F 80 00 63 08 AB 03
25 0F 90 00 63 04 AB 03 25 0F B0 00 63 00 AB 03
13 0F 00 00 63 04 0F 00 67 00 0F 00 73 2F 20 34
63 54 0F 00 6F 00 40 00 25 E1 91 53 17 1F 00 00
''';

      final storage = SparseMemoryStorage(addrWidth: 32, dataWidth: 32)
        ..loadMemString(hex)
        ..loadMemString(hex);

      final expected = [
        0x0480006f,
        0x34202f73,
        0x00800f25,
        0x03ab0863,
        0x00900f25,
        0x03ab0463,
        0x00b00f25,
        0x03ab0063,
        0x00000f13,
        0x000f0463,
        0x000f0067,
        0x34202f73,
        0x000f5463,
        0x0040006f,
        0x5391e125,
      ];

      for (var i = 0; i < expected.length; i++) {
        final addr = LogicValue.ofInt(0x80000000 + i * 4, 32);
        final expectedData = LogicValue.ofInt(expected[i], 32);
        expect(
          storage.getData(addr)!.toInt(),
          equals(expectedData.toInt()),
          reason: 'Data at address $addr '
              'should be $expectedData but was '
              '${storage.getData(addr)!}',
        );
      }
    });

    test('store 32-bit 1-per-addr data', () {
      final storage = SparseMemoryStorage(addrWidth: 8, dataWidth: 32);
      for (var i = 0; i < 10; i++) {
        storage.setData(
            LogicValue.ofInt(i, 8), LogicValue.ofInt(i, 4).replicate(8));
      }

      final memStr = storage.dumpMemString(bitsPerAddress: 32);

      expect(memStr, '''
@0
00000000
11111111
22222222
33333333
44444444
55555555
66666666
77777777
88888888
99999999
''');
    });

    test('binary radix read and write', () {
      const data = '''
@2
00000000
11111111
01010101
1010 1111
''';

      final storage = SparseMemoryStorage(addrWidth: 8, dataWidth: 8)
        ..loadMemString(data, radix: 2);

      final memStr = storage.dumpMemString(radix: 2);

      const expected = '''
@2
00000000
11111111
01010101
11111010
''';

      expect(memStr, expected);
    });

    group('non-word-aligned section address', () {
      // Regression tests for the fix that pre-fills lower byte positions when
      // a hex section starts at a non-word-aligned address.

      test('lower bytes are zero-padded when no prior data exists', () {
        // @1 means byte 1 of the first 32-bit word (address 0x00).
        // Bytes below the start offset should be filled with 0x00.
        const hex = '''
@1
AA BB CC
''';
        final storage = SparseMemoryStorage(addrWidth: 32, dataWidth: 32)
          ..loadMemString(hex);

        // Word at 0x00: byte0=0x00 (padding), byte1=0xAA, byte2=0xBB,
        // byte3=0xCC → little-endian word = 0xCCBBAA00
        expect(
          storage.getData(LogicValue.ofInt(0x00, 32))!.toInt(),
          equals(0xCCBBAA00),
        );
      });

      test('lower bytes are preserved when prior section already wrote them',
          () {
        // First section writes 0x11 0x22 0x33 0x44 starting at byte 0.
        // Second section starts at byte 1 of the same word; byte 0 (0x11)
        // must be preserved rather than zeroed out.
        const hex = '''
@0
11 22 33 44
@1
AA BB CC
''';
        final storage = SparseMemoryStorage(addrWidth: 32, dataWidth: 32)
          ..loadMemString(hex);

        // Word at 0x00: byte0=0x11 (preserved), byte1=0xAA, byte2=0xBB,
        // byte3=0xCC → little-endian word = 0xCCBBAA11
        expect(
          storage.getData(LogicValue.ofInt(0x00, 32))!.toInt(),
          equals(0xCCBBAA11),
        );
      });

      test('offset of 3 bytes with no prior data is zero-padded correctly', () {
        // @3 means byte 3 of the first word; bytes 0-2 should be zero-padded.
        const hex = '''
@3
AA
''';
        final storage = SparseMemoryStorage(addrWidth: 32, dataWidth: 32)
          ..loadMemString(hex);

        // Word at 0x00: bytes 0-2 = 0x00, byte3 = 0xAA → 0xAA000000
        expect(
          storage.getData(LogicValue.ofInt(0x00, 32))!.toInt(),
          equals(0xAA000000),
        );
      });
    });

    test('comments and whitespace and out of order work properly', () {
      const data = '''

@100
00000000
//11111111
2222 //2222

33333333  // some comment
4444//4444
@80
5555 4321

// @100
65432100
77777 777


8 8888887
 9876 
54 3 
2


''';

      final storage = SparseMemoryStorage(addrWidth: 12, dataWidth: 32)
        ..loadMemString(data, bitsPerAddress: 32);

      final memStr = storage.dumpMemString(bitsPerAddress: 32);

      const expected = '''
@80
43215555
65432100
77777777
88888878
23549876
@100
00000000
33332222
44443333
''';

      expect(memStr, expected);
    });
  });
}
