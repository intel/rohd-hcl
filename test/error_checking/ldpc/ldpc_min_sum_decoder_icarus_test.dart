// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ldpc_min_sum_decoder_icarus_test.dart
// Generated-SystemVerilog compilation test for LDPC min-sum decoding.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_min_sum_decoder.dart';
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

  test('typed iterative min-sum decoder compiles in Icarus', () async {
    final code = QcLdpcCode(
      baseMatrix: const [
        [0, 0, 0, -1],
        [0, 1, -1, 0],
      ],
      liftingSize: 3,
      parityBlockColumns: const [2, 3],
    );
    final functor = floodingMinSumLdpcDecoderFunctor(
      maxIterations: 8,
      normalizationNumerator: 3,
      normalizationShift: 2,
      offset: 1,
    );
    final decoder = functor.buildTyped(
      clk: Logic(),
      reset: Logic(),
      code: code,
      llrWidth: 5,
      upstream: ReadyValidCodecInterface(
        TypedLogicArray(
          [code.length],
          ({name}) => Logic(name: name, width: 5),
          valueCodec: LogicValueCodec.logicValue,
          name: 'receivedLlrs',
        ),
      ),
      downstream: ReadyValidCodecInterface(
        LogicStructure([
          Logic(name: 'low', width: 3),
          Logic(name: 'high', width: 3),
        ], name: 'decodedMessage'),
      ),
      name: 'decoder',
    ) as Module;
    await decoder.build();
    final directory = Directory.systemTemp.createTempSync(
      'rohd_hcl_ldpc_decoder_',
    );
    final sourcePath = '${directory.path}/ldpc_decoder.sv';
    try {
      File(sourcePath).writeAsStringSync(decoder.dumpSystemVerilog());
      final result = Process.runSync('iverilog', [
        '-g2012',
        '-tnull',
        sourcePath,
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    } finally {
      directory.deleteSync(recursive: true);
    }
  });
}
