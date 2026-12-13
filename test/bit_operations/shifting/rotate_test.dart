// Copyright (C) 2023-2024 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// rotate_test.dart
// Tests for rotating
//
// 2023 February 17
// Author: Max Korbel <max.korbel@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  group('rotate left', () {
    group('Logic', () {
      test('by int', () {
        final orig = Logic(width: 8)..put(0xf0);
        expect(orig.rotateLeft(4).value.toInt(), equals(0x0f));
        expect(orig.rotateLeft(1).value.toInt(), equals(0xe1));
        expect(orig.rotateLeft(1 + 8).value.toInt(), equals(0xe1));
      });
      test('by Logic', () {
        final orig = Logic(width: 8)..put(0xf0);
        expect(orig.rotateLeft(Const(4, width: 4)).value.toInt(), equals(0x0f));
        expect(orig.rotateLeft(Const(1, width: 5)).value.toInt(), equals(0xe1));
        expect(
          orig.rotateLeft(Const(1 + 8, width: 10), maxAmount: 16).value.toInt(),
          equals(0xe1),
        );
      });
      test('by Logic with Module and maxAmount', () {
        expect(
            RotateLeft(
              Const(0xf000, width: 16),
              Const(4, width: 8),
              maxAmount: 4,
            ).rotated.value,
            equals(LogicValue.ofInt(0xf, 16)));
      });
    });

    test('LogicValue', () {
      final orig = LogicValue.ofInt(0xf0, 8);
      expect(orig.rotateLeft(4).toInt(), equals(0x0f));
      expect(orig.rotateLeft(1).toInt(), equals(0xe1));
      expect(orig.rotateLeft(1 + 8).toInt(), equals(0xe1));
    });
  });

  group('rotate right', () {
    group('Logic', () {
      test('by int', () {
        final orig = Logic(width: 8)..put(0xf0);
        expect(orig.rotateRight(4).value.toInt(), equals(0x0f));
        expect(orig.rotateRight(1).value.toInt(), equals(0x78));
        expect(orig.rotateRight(1 + 8).value.toInt(), equals(0x78));
      });
      test('by Logic', () {
        final orig = Logic(width: 8)..put(0xf0);
        expect(
          orig.rotateRight(Const(4, width: 4)).value.toInt(),
          equals(0x0f),
        );
        expect(
          orig.rotateRight(Const(1, width: 5)).value.toInt(),
          equals(0x78),
        );
        expect(
          orig
              .rotateRight(Const(1 + 8, width: 10), maxAmount: 16)
              .value
              .toInt(),
          equals(0x78),
        );
      });
    });

    test('LogicValue', () {
      final orig = LogicValue.ofInt(0xf0, 8);
      expect(orig.rotateRight(4).toInt(), equals(0x0f));
      expect(orig.rotateRight(1).toInt(), equals(0x78));
      expect(orig.rotateRight(1 + 8).toInt(), equals(0x78));
    });
  });

  test('rotate type exception', () {
    expect(() => Logic().rotateLeft('badType'),
        throwsA(const TypeMatcher<RohdHclException>()));
    expect(() => Logic().rotateLeft(null), throwsA(isA<RohdHclException>()));
  });

  test('fixed negative amounts rotate in the opposite direction', () {
    final original = Const(0xf0, width: 8);
    expect(original.rotateLeft(-1).value.toInt(), 0x78);
    expect(original.rotateRight(-1).value.toInt(), 0xe1);
  });

  test('generated rotators retain their released module names', () async {
    Logic word() => Logic(width: 8);
    final rotators = {
      RotateLeft(word(), Logic(width: 4)): 'RotateLeft_W8',
      RotateRight(word(), Logic(width: 4)): 'RotateRight_W8',
      RotateLeftFixed(word(), 1): 'RotateLeftFixed_W8',
      RotateRightFixed(word(), 1): 'RotateRightFixed_W8',
    };
    for (final entry in rotators.entries) {
      await entry.key.build();
      expect(
          entry.key.dumpSystemVerilog(), contains('module ${entry.value} ('));
    }
  });
}
