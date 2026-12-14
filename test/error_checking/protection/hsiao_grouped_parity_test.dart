// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// hsiao_grouped_parity_test.dart
// Tests for Hsiao Grouped Parity.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../environment/icarus_test_utils.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('grouped parity detects corruption in each group', () async {
    final data = Logic(width: 10);
    final transmitter = GroupedParityTransmitter(data, groupSize: 4);
    final error = Logic(width: transmitter.transmission.width);
    final receiver = GroupedParityReceiver(
      transmitter.transmission ^ error,
      groupSize: 4,
    );
    await receiver.build();

    data.put(0x155);
    error.put(0);
    expect(receiver.error.value.toBool(), isFalse);
    error.put(1 << 2);
    expect(receiver.error.value.toBool(), isTrue);
    error.put(0);
    expect(receiver.error.value.toBool(), isFalse);
  });

  test('odd grouped parity protects partial groups and every transmitted bit',
      () async {
    final data = Logic(width: 10)..put(0x155);
    final odd = GroupedParityTransmitter(data, groupSize: 4, oddParity: true);
    final even = GroupedParityTransmitter(data, groupSize: 4);
    final fault = Logic(width: odd.transmission.width)..put(0);
    final receiver = GroupedParityReceiver(
      odd.transmission ^ fault,
      groupSize: 4,
      oddParity: true,
    );
    await receiver.build();
    expect(odd.code.value.toInt(), 3);
    expect(even.code.value.toInt(), 4);
    expect(receiver.error.value, LogicValue.zero);
    expect(odd.definitionName, isNot(even.definitionName));
    for (var bit = 0; bit < fault.width; bit++) {
      fault.put(1 << bit);
      expect(receiver.error.value, LogicValue.one, reason: 'bit $bit');
    }
    fault.put(LogicValue.filled(fault.width, LogicValue.x));
    expect(receiver.error.value.isValid, isFalse);
  });

  test('Hsiao SECDED corrects every single-bit data error', () async {
    for (var dataWidth = 1; dataWidth <= 8; dataWidth++) {
      final data = Logic(width: dataWidth);
      final transmitter = HsiaoEccTransmitter(data);
      final error = Logic(width: transmitter.transmission.width);
      final receiver = HsiaoEccReceiver(transmitter.transmission ^ error);
      await receiver.build();

      for (var bit = 0; bit < transmitter.transmission.width; bit++) {
        data.put((1 << dataWidth) - 1);
        error.put(BigInt.one << bit);
        expect(receiver.correctableError.value.toBool(), isTrue,
            reason: 'data width $dataWidth, bit $bit');
        expect(receiver.uncorrectableError.value.toBool(), isFalse,
            reason: 'data width $dataWidth, bit $bit');
        expect(
            receiver.correctedData!.value.toInt(), equals((1 << dataWidth) - 1),
            reason: 'data width $dataWidth, bit $bit');
      }

      data.put(0);
      error.put(BigInt.one | (BigInt.one << 1));
      expect(receiver.correctableError.value.toBool(), isFalse);
      expect(receiver.uncorrectableError.value.toBool(), isTrue);
    }
  });

  test('Hsiao SECDED corrects a structured payload and reports status',
      () async {
    final data = LogicStructure(
        [Logic(name: 'low', width: 2), Logic(name: 'high', width: 2)])
      ..put(0xa);
    final transmitter = HsiaoEccTransmitter(data);
    final receiver = HsiaoEccReceiver(
      transmitter.transmission ^
          Const(1, width: transmitter.transmission.width),
      dataSchema: data,
    );
    await receiver.build();

    expect(receiver.originalData.value.toInt(), 0xb);
    expect(receiver.decodeStatus.data.elements.first.value.toInt(), 2);
    expect(receiver.decodeStatus.data.value.toInt(), 0xa);
    expect(receiver.decodeStatus.corrected.value, LogicValue.one);
  });

  test('Hsiao SECDED vectors agree with generated RTL', () async {
    final receiver = HsiaoEccReceiver(Logic(width: 10));
    await receiver.build();

    final vectors = [
      Vector(
        {'transmission': 90},
        {
          'syndrome': 0,
          'correctable_error': 0,
          'uncorrectable_error': 0,
          'error': 0,
          'corrected_data': 10,
        },
      ),
      Vector(
        {'transmission': 91},
        {
          'syndrome': 7,
          'correctable_error': 1,
          'uncorrectable_error': 0,
          'error': 1,
          'corrected_data': 10,
        },
      ),
      Vector(
        {'transmission': 89},
        {
          'syndrome': 12,
          'correctable_error': 0,
          'uncorrectable_error': 1,
          'error': 1,
          'corrected_data': 9,
        },
      ),
    ];

    await SimCompare.checkFunctionalVector(receiver, vectors);
    checkIverilogVector(receiver, vectors);
  });
}
