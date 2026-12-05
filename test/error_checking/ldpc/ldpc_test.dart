// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ldpc_test.dart
// Tests for LDPC descriptors, encoding, and syndrome calculation.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_matrix.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_encoder.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_ready_valid_encoder.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_syndrome_calculator.dart';
import 'package:rohd_hcl/src/error_control/ldpc/qc_ldpc_triangular_encoder.dart';
import 'package:rohd_hcl/src/exceptions.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_codec.dart';
// Required when the supported ROHD release lacks module convenience APIs.
// ignore: unused_import
import 'package:rohd_hcl/src/rohd_compatibility.dart';
import 'package:test/test.dart';

void main() {
  setUp(() async {
    await Simulator.reset();
  });

  tearDown(() async {
    await Simulator.reset();
  });

  test('expands a quasi-cyclic matrix and systematically encodes every message',
      () {
    final code = _smallQcCode();

    expect(code.length, 12);
    expect(code.messageBits, 6);
    expect(code.parityBits, 6);
    expect(code.parityColumns, [6, 7, 8, 9, 10, 11]);
    expect(code.messageColumns, [0, 1, 2, 3, 4, 5]);
    expect(code.checkDegrees, everyElement(3));
    expect(code.variableDegrees.take(6), everyElement(2));
    expect(code.variableDegrees.skip(6), everyElement(1));

    for (var message = 0; message < 1 << code.messageBits; message++) {
      final encoded = code.encode(BigInt.from(message));
      expect(
        code.syndrome(encoded),
        BigInt.zero,
        reason: 'message=$message encoded=${encoded.toRadixString(2)}',
      );
      expect(code.extractMessage(encoded), BigInt.from(message));
    }
  });

  test('automatically selects an invertible parity submatrix', () {
    final code = LdpcCode(
      parityCheckMatrix: BinaryMatrix(
        [BigInt.from(0x55), BigInt.from(0x66), BigInt.from(0x78)],
        columnCount: 7,
      ),
    );

    expect(code.parityColumns.length, code.parityBits);
    expect(code.parityColumns.toSet().length, code.parityBits);
    for (var message = 0; message < 1 << code.messageBits; message++) {
      expect(code.isCodeword(code.encode(BigInt.from(message))), isTrue);
    }
  });

  test('builds a conflict-free partially parallel QC layer schedule', () {
    final code = _smallQcCode();
    final schedule = QcLdpcLayerSchedule(code: code, parallelism: 3);
    final scheduledEdges = <int>[];

    expect(schedule.groupsPerLayer, 1);
    expect(schedule.stepCount, code.baseRowCount);
    expect(schedule.variableBankCount, code.baseColumnCount * 3);
    expect(schedule.variableBankDepth, 1);
    expect(schedule.messageBankCount, code.baseConnectionCount * 3);
    expect(schedule.messageBankDepth, 1);

    for (final step in schedule.steps) {
      final edges = step.laneEdges.expand((lane) => lane).toList();
      expect(
        edges.map((edge) => edge.variableBank).toSet().length,
        edges.length,
        reason: 'variable banks must be unique in step '
            '${step.baseRow}:${step.group}',
      );
      expect(
        edges.map((edge) => edge.messageBank).toSet().length,
        edges.length,
        reason: 'message banks must be unique in step '
            '${step.baseRow}:${step.group}',
      );
      scheduledEdges.addAll(edges.map((edge) => edge.edgeIndex));
    }
    expect(scheduledEdges, hasLength(code.edgeCount));
    expect(
      scheduledEdges.toSet(),
      equals(Set<int>.from(List.generate(code.edgeCount, (index) => index))),
    );
    expect(
      () => QcLdpcLayerSchedule(code: code, parallelism: 2),
      throwsArgumentError,
    );
  });

  test('hardware encoder matches the descriptor', () async {
    final code = _smallQcCode();
    final messageInput = Logic(width: code.messageBits);
    final encoder = LdpcEncoder(messageInput, code: code);
    await encoder.build();
    unawaited(Simulator.run());

    for (var message = 0; message < 1 << code.messageBits; message++) {
      messageInput.inject(message);
      await Simulator.tick();
      expect(
        encoder.codeword.value.toBigInt(),
        code.encode(BigInt.from(message)),
        reason: 'message=$message',
      );
    }
    await Simulator.endSimulation();
  });

  test('dense encoder functor preserves the common encoder contract', () async {
    final code = _smallQcCode();
    final encoder = denseLdpcEncoderFunctor(
      message: Logic(width: code.messageBits),
      code: code,
      name: 'selectedEncoder',
    );

    expect(denseLdpcEncoderFunctor.identity, 'denseGenerator');
    expect(encoder.code, same(code));
    expect(encoder.codeword.width, code.length);
    await (encoder as Module).build();
  });

  test('triangular QC encoder matches the dense encoder for every message',
      () async {
    final code = _smallQcCode();
    final messageInput = Logic(width: code.messageBits);
    final encoder = QcLdpcTriangularEncoder(messageInput, code: code);
    await encoder.build();
    unawaited(Simulator.run());

    for (var message = 0; message < 1 << code.messageBits; message++) {
      messageInput.inject(message);
      await Simulator.tick();
      expect(
        encoder.codeword.value.toBigInt(),
        code.encode(BigInt.from(message)),
        reason: 'message=$message',
      );
    }
    await Simulator.endSimulation();
  });

  test('framed encoder accepts a replaceable QC implementation', () async {
    final code = _smallQcCode();
    final upstream = ReadyValidCodecInterface(
      Logic(width: code.messageBits, name: 'qcMessage'),
    );
    final downstream = ReadyValidCodecInterface(
      Logic(width: code.length, name: 'qcCodeword'),
    );
    final encoder = LdpcReadyValidEncoder(
      code: code,
      upstream: upstream,
      downstream: downstream,
      encoderImplementation: triangularQcLdpcEncoderFunctor,
    );
    await encoder.build();

    expect(
      encoder.dumpSystemVerilog(),
      contains('module QcLdpcTriangularEncoder_'),
    );
  });

  test('hardware syndrome identifies unsatisfied checks', () async {
    final code = _smallQcCode();
    final codewordInput = Logic(width: code.length);
    final calculator = LdpcSyndromeCalculator(codewordInput, code: code);
    await calculator.build();
    final encoded = code.encode(BigInt.from(0x2d));
    final corrupted = encoded ^ (BigInt.one << 1);
    final expectedSyndrome = code.syndrome(corrupted);
    unawaited(Simulator.run());

    codewordInput.inject(encoded);
    await Simulator.tick();
    expect(calculator.syndrome.value.toBigInt(), BigInt.zero);
    expect(calculator.validCodeword.value, LogicValue.one);
    expect(calculator.unsatisfiedCheckCount.value.toInt(), 0);

    codewordInput.inject(corrupted);
    await Simulator.tick();
    expect(calculator.syndrome.value.toBigInt(), expectedSyndrome);
    expect(calculator.validCodeword.value, LogicValue.zero);
    expect(
      calculator.unsatisfiedCheckCount.value.toInt(),
      _populationCount(expectedSyndrome),
    );
    await Simulator.endSimulation();
  });

  test('framed encoder preserves markers and backpressure', () async {
    final code = _smallQcCode();
    final upstream = ReadyValidCodecInterface(
      Logic(width: code.messageBits, name: 'message'),
    );
    final downstream = ReadyValidCodecInterface(
      Logic(width: code.length, name: 'codeword'),
    );
    final encoder = LdpcReadyValidEncoder(
      code: code,
      upstream: upstream,
      downstream: downstream,
    );
    await encoder.build();
    unawaited(Simulator.run());

    upstream.data.data.inject(0x2d);
    upstream.data.start.inject(1);
    upstream.data.last.inject(1);
    upstream.valid.inject(1);
    downstream.ready.inject(0);
    await Simulator.tick();

    expect(upstream.ready.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.one);
    expect(
      downstream.data.data.value.toBigInt(),
      code.encode(BigInt.from(0x2d)),
    );
    expect(downstream.data.start.value, LogicValue.one);
    expect(downstream.data.last.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('software min-sum corrects every single hard-decision error', () {
    final code = _smallQcCode();
    for (var message = 0; message < 1 << code.messageBits; message++) {
      final encoded = code.encode(BigInt.from(message));
      for (var errorBit = 0; errorBit < code.length; errorBit++) {
        final received = encoded ^ (BigInt.one << errorBit);
        final result = code.decodeMinSum(
          _llrsFor(received, code.length),
          llrWidth: 5,
          maxIterations: 8,
        );
        expect(
          result.converged,
          isTrue,
          reason: 'message=$message errorBit=$errorBit',
        );
        expect(
          result.codeword,
          encoded,
          reason: 'message=$message errorBit=$errorBit',
        );
        expect(result.message, BigInt.from(message));
        expect(result.corrected, isTrue);
      }
    }
  });

  test('rejects rank, connectivity, and quasi-cyclic configuration errors', () {
    expect(
      () => LdpcCode(
        parityCheckMatrix: BinaryMatrix(
          [BigInt.from(3), BigInt.from(3)],
          columnCount: 3,
        ),
      ),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => LdpcCode(
        parityCheckMatrix: BinaryMatrix(
          [BigInt.from(3), BigInt.from(5)],
          columnCount: 4,
        ),
      ),
      throwsA(isA<RohdHclException>()),
    );
    expect(
      () => QcLdpcCode(
        baseMatrix: const [
          [0, 3, -1],
        ],
        liftingSize: 3,
      ),
      throwsA(isA<RohdHclException>()),
    );
  });
}

QcLdpcCode _smallQcCode() => QcLdpcCode(
      baseMatrix: const [
        [0, 0, 0, -1],
        [0, 1, -1, 0],
      ],
      liftingSize: 3,
      parityBlockColumns: const [2, 3],
    );

List<int> _llrsFor(BigInt codeword, int length, {int magnitude = 6}) => [
      for (var bit = 0; bit < length; bit++)
        _llrForBit(codeword, bit, magnitude),
    ];

int _llrForBit(BigInt codeword, int bit, int magnitude) =>
    ((codeword >> bit) & BigInt.one) == BigInt.zero ? magnitude : -magnitude;

int _populationCount(BigInt value) {
  var count = 0;
  while (value != BigInt.zero) {
    count++;
    value &= value - BigInt.one;
  }
  return count;
}
