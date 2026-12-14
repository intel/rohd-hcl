// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// crc_simcompare_test.dart
// Descriptor, functional, and generated RTL tests for CRC components.
//
// 2026 October 9
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:convert';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../environment/icarus_test_utils.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('standard profiles match published check values', () {
    final checkBytes = ascii.encode('123456789');
    for (final standard in CrcStandard.values) {
      final configuration = CrcConfiguration.standard(standard);
      expect(
        configuration.checksumBytes(checkBytes),
        BigInt.from(standard.check),
        reason: '${standard.name} check value mismatch.',
      );

      final checksumByteCount = standard.width ~/ 8;
      final checksumBytes = List<int>.generate(checksumByteCount, (index) {
        final byteIndex =
            standard.reflectInput ? index : checksumByteCount - 1 - index;
        return (standard.check >> (8 * byteIndex)) & 0xff;
      });
      expect(
        configuration.remainderBytes([...checkBytes, ...checksumBytes]),
        BigInt.from(standard.residue),
        reason: '${standard.name} residue mismatch.',
      );
    }
  });

  test('parallel descriptors match repeated serial advancement', () {
    for (final standard in CrcStandard.values) {
      final configuration = CrcConfiguration.standard(standard);
      for (final inputWidth in [1, 3, 8]) {
        final descriptor = CrcDescriptor(
          configuration: configuration,
          inputWidth: inputWidth,
        );
        final state = configuration.initialValue;
        final data = (BigInt.one << inputWidth) - BigInt.one;
        expect(
          descriptor.recurrence.advance(state, input: data),
          configuration.advance(state, data, beatWidth: inputWidth),
          reason: '${standard.name}, inputWidth=$inputWidth.',
        );
      }
    }
  });

  for (final standard in CrcStandard.values) {
    test('${standard.name} parallel CRC matches functional and RTL', () async {
      final configuration = CrcConfiguration.standard(standard);
      final crc = ParallelCrc(
        clk: Logic(),
        reset: Logic(),
        dataIn: Logic(width: 8),
        enable: Logic(),
        clear: Logic(),
        configuration: configuration,
      );
      await crc.build();

      expect(
        crc.subModules.whereType<BinaryLinearRecurrence>(),
        hasLength(1),
        reason: 'ParallelCrc must compose BinaryLinearRecurrence.',
      );

      var state = configuration.initialValue;
      final vectors = <Vector>[
        Vector({
          'clk': 0,
          'reset': 1,
          'enable': 0,
          'clear': 0,
          'data_in': 0,
        }, {}),
        Vector({
          'clk': 1,
          'reset': 1,
          'enable': 0,
          'clear': 0,
          'data_in': 0,
        }, {}),
      ];

      void addCycle(int byte, {bool enable = true, bool clear = false}) {
        final next =
            configuration.advance(state, BigInt.from(byte), beatWidth: 8);
        vectors
          ..add(Vector({
            'clk': 0,
            'reset': 0,
            'enable': enable ? 1 : 0,
            'clear': clear ? 1 : 0,
            'data_in': byte,
          }, {
            'remainder': state,
            'next_remainder': next,
            'checksum': configuration.finalize(state),
            'next_checksum': configuration.finalize(next),
          }))
          ..add(Vector({
            'clk': 1,
            'reset': 0,
            'enable': enable ? 1 : 0,
            'clear': clear ? 1 : 0,
            'data_in': byte,
          }, {}));
        if (clear) {
          state = configuration.initialValue;
        } else if (enable) {
          state = next;
        }
      }

      addCycle(0xa5, enable: false);
      addCycle(0x5a);
      addCycle(0xff, clear: true);
      ascii.encode('123456789').forEach(addCycle);
      addCycle(0, enable: false);

      expect(configuration.finalize(state), BigInt.from(standard.check));
      await SimCompare.checkFunctionalVector(crc, vectors);
      checkIverilogVector(crc, vectors);
    });
  }

  for (final standard in [
    CrcStandard.crc8Smbus,
    CrcStandard.crc16Arc,
  ]) {
    test('${standard.name} serial CRC matches the standard check', () async {
      final configuration = CrcConfiguration.standard(standard);
      final crc = SerialCrc(
        clk: Logic(),
        reset: Logic(),
        dataIn: Logic(),
        configuration: configuration,
      );
      await crc.build();

      var state = configuration.initialValue;
      final vectors = <Vector>[
        Vector({'clk': 0, 'reset': 1, 'data_in': 0}, {}),
        Vector({'clk': 1, 'reset': 1, 'data_in': 0}, {}),
      ];
      for (final byte in ascii.encode('123456789')) {
        final bitIndices = configuration.reflectInput
            ? List<int>.generate(8, (index) => index)
            : List<int>.generate(8, (index) => 7 - index);
        for (final bitIndex in bitIndices) {
          final bit = (byte >> bitIndex) & 1;
          final next = configuration.advanceBit(state, bit: bit != 0);
          vectors
            ..add(Vector({
              'clk': 0,
              'reset': 0,
              'data_in': bit,
            }, {
              'remainder': state,
              'next_remainder': next,
              'checksum': configuration.finalize(state),
              'next_checksum': configuration.finalize(next),
            }))
            ..add(Vector({
              'clk': 1,
              'reset': 0,
              'data_in': bit,
            }, {}));
          state = next;
        }
      }
      vectors.add(Vector({
        'clk': 0,
        'reset': 0,
        'data_in': 0,
      }, {
        'checksum': standard.check,
      }));

      await SimCompare.checkFunctionalVector(crc, vectors);
      checkIverilogVector(crc, vectors);
    });
  }

  test('output reflection and final XOR match generated RTL', () async {
    final configuration = CrcConfiguration(
      polynomial: BinaryPolynomial.fromExponents(const [4, 1, 0]),
      reflectOutput: true,
      finalXor: BigInt.from(0xa),
    );
    final crc = ParallelCrc(
      clk: Logic(),
      reset: Logic(),
      dataIn: Logic(width: 4),
      configuration: configuration,
    );
    await crc.build();

    final next =
        configuration.advance(BigInt.zero, BigInt.from(0xb), beatWidth: 4);
    final vectors = [
      Vector({'clk': 0, 'reset': 1, 'data_in': 0}, {}),
      Vector({'clk': 1, 'reset': 1, 'data_in': 0}, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'data_in': 0xb
      }, {
        'remainder': 0,
        'next_remainder': next,
        'checksum': configuration.finalize(BigInt.zero),
        'next_checksum': configuration.finalize(next),
      }),
      Vector({'clk': 1, 'reset': 0, 'data_in': 0xb}, {}),
      Vector({
        'clk': 0,
        'reset': 0,
        'data_in': 0
      }, {
        'remainder': next,
        'checksum': configuration.finalize(next),
      }),
    ];

    await SimCompare.checkFunctionalVector(crc, vectors);
    checkIverilogVector(crc, vectors);
  });

  test('validates CRC configurations and serial input width', () {
    expect(
      () => CrcConfiguration(
        polynomial: BinaryPolynomial.fromExponents(const [4, 1]),
      ),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => CrcConfiguration(
        polynomial: BinaryPolynomial.fromExponents(const [4, 1, 0]),
        initialValue: BigInt.from(16),
      ),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => SerialCrc(
        clk: Logic(),
        reset: Logic(),
        dataIn: Logic(width: 2),
        configuration: CrcConfiguration.standard(CrcStandard.crc8Smbus),
      ),
      throwsA(isA<PortWidthMismatchException>()),
    );
  });
}
