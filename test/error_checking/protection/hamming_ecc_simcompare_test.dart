// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// hamming_ecc_simcompare_test.dart
// Functional and generated RTL tests for Hamming ECC.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../environment/icarus_test_utils.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  for (final hammingType in HammingType.values) {
    test('${hammingType.name} reports syndromes and errors in RTL', () async {
      const dataWidth = 4;
      final effectiveTransmissionWidth =
          _transmissionWidth(dataWidth, hammingType);
      final receiver = HammingEccReceiver(
        Logic(width: effectiveTransmissionWidth),
        hammingType: hammingType,
      );
      await receiver.build();

      final vectors = <Vector>[];
      for (var data = 0; data < (1 << dataWidth); data++) {
        final encoded = _encodeTransmission(data, dataWidth, hammingType);
        vectors.add(_receiverVector(
          encoded,
          dataWidth,
          hammingType,
          originalData: data,
          expectCorrection: true,
        ));

        for (var bit = 0; bit < effectiveTransmissionWidth; bit++) {
          vectors.add(_receiverVector(
            encoded ^ (1 << bit),
            dataWidth,
            hammingType,
            originalData: data,
            expectCorrection: true,
          ));
        }
      }

      if (hammingType != HammingType.sec) {
        final encoded = _encodeTransmission(0xb, dataWidth, hammingType);
        for (var first = 0; first < effectiveTransmissionWidth; first++) {
          for (var second = first + 1;
              second < effectiveTransmissionWidth;
              second++) {
            vectors.add(_receiverVector(
              encoded ^ (1 << first) ^ (1 << second),
              dataWidth,
              hammingType,
              originalData: 0xb,
              expectCorrection: false,
            ));
          }
        }
      }

      await SimCompare.checkFunctionalVector(receiver, vectors);
      checkIverilogVector(receiver, vectors);
    });
  }

  test('transmitter composes a balanced binary transform', () async {
    final transmitter = HammingEccTransmitter(
      Logic(width: 11),
      hammingType: HammingType.secded,
    );
    await transmitter.build();

    expect(
      transmitter.subModules.whereType<BinaryLinearTransform>(),
      hasLength(1),
      reason: 'Hamming parity generation must use BinaryLinearTransform.',
    );
    expect(
      transmitter.definitionName,
      'HammingEccTransmitter_W11_secded',
    );
  });

  test('receiver rejects widths that are not valid shortened Hamming codes',
      () {
    expect(
      () => HammingEccReceiver(Logic(width: 4)),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => HammingEccReceiver(
        Logic(width: 5),
        hammingType: HammingType.secded,
      ),
      throwsA(isA<RohdHclException>()),
    );
  });
}

Vector _receiverVector(
  int received,
  int dataWidth,
  HammingType hammingType, {
  required int originalData,
  required bool expectCorrection,
}) {
  final dataMask = (1 << dataWidth) - 1;
  final receivedData = received & dataMask;
  final receivedCode = received >> dataWidth;
  final expectedCode = _encodeCode(receivedData, dataWidth, hammingType);
  final hammingCodeWidth = _hammingCodeWidth(dataWidth);
  final syndrome =
      (receivedCode ^ expectedCode) & ((1 << hammingCodeWidth) - 1);
  final oddErrorCount = _isOddPopulationCount(received);

  final correctable = switch (hammingType) {
    HammingType.sec => syndrome != 0,
    HammingType.sedded => false,
    HammingType.secded => oddErrorCount,
    HammingType.seddedted => false,
  };
  final uncorrectable = switch (hammingType) {
    HammingType.sec => false,
    HammingType.sedded => syndrome != 0,
    HammingType.secded => !oddErrorCount && syndrome != 0,
    HammingType.seddedted => oddErrorCount || syndrome != 0,
  };

  final outputs = <String, dynamic>{
    'code': receivedCode,
    'original_data': receivedData,
    'syndrome': syndrome,
    'correctable_error': correctable ? 1 : 0,
    'uncorrectable_error': uncorrectable ? 1 : 0,
    'error': correctable || uncorrectable ? 1 : 0,
  };
  if (hammingType.hasCorrection && expectCorrection) {
    outputs['corrected_data'] = originalData;
  }
  return Vector({'transmission': received}, outputs);
}

int _encodeTransmission(int data, int dataWidth, HammingType hammingType) =>
    (_encodeCode(data, dataWidth, hammingType) << dataWidth) | data;

int _encodeCode(int data, int dataWidth, HammingType hammingType) {
  final hammingCodeWidth = _hammingCodeWidth(dataWidth);
  var code = 0;
  var dataIndex = 0;
  for (var position = 1; position <= dataWidth + hammingCodeWidth; position++) {
    if (!_isPowerOfTwo(position)) {
      if (((data >> dataIndex) & 1) != 0) {
        code ^= position;
      }
      dataIndex++;
    }
  }

  if (hammingType.hasExtraParityBit) {
    final hammingTransmission = (code << dataWidth) | data;
    if (_isOddPopulationCount(hammingTransmission)) {
      code |= 1 << hammingCodeWidth;
    }
  }
  return code;
}

int _transmissionWidth(int dataWidth, HammingType hammingType) =>
    dataWidth +
    _hammingCodeWidth(dataWidth) +
    (hammingType.hasExtraParityBit ? 1 : 0);

int _hammingCodeWidth(int dataWidth) {
  var width = 1;
  while ((1 << width) < dataWidth + width + 1) {
    width++;
  }
  return width;
}

bool _isPowerOfTwo(int value) => value > 0 && (value & (value - 1)) == 0;

bool _isOddPopulationCount(int value) {
  var parity = false;
  while (value != 0) {
    parity = !parity;
    value &= value - 1;
  }
  return parity;
}
