// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// storage_ldpc_icarus_test.dart
// Generated-SystemVerilog compilation for storage LDPC components.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_polynomial.dart';
import 'package:rohd_hcl/src/dataflow/layout/permutation_descriptor.dart';
import 'package:rohd_hcl/src/error_control/crc/crc_configuration.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/error_control/ldpc/qc_ldpc_memory_layered_min_sum_decoder.dart';
import 'package:rohd_hcl/src/error_control/ldpc/qc_ldpc_triangular_encoder.dart';
import 'package:rohd_hcl/src/error_control/ldpc/storage_ldpc_page.dart';
import 'package:rohd_hcl/src/error_control/ldpc/storage_ldpc_reliability_monitor.dart';
import 'package:rohd_hcl/src/error_control/ldpc/storage_ldpc_retry_controller.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_codec.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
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

  test('memory-backed layered decoder compiles in Icarus', () async {
    if (!SimCompare.canRunIcarus(buildOnly: true)) {
      return;
    }
    final code = _smallQcCode();
    final decoder = ReadyValidQcLdpcMemoryLayeredMinSumDecoder(
      clk: Logic(),
      reset: Logic(),
      code: code,
      schedule: QcLdpcLayerSchedule(code: code, parallelism: 3),
      llrWidth: 5,
      maxIterations: 8,
      upstream: ReadyValidCodecInterface(
        Logic(width: code.length * 5, name: 'receivedLlrs'),
      ),
      downstream: ReadyValidCodecInterface(
        Logic(width: code.messageBits, name: 'decodedMessage'),
      ),
    );
    await _expectCompiles(decoder, 'memory_layered_decoder');
  });

  test('structured CRC page encoder compiles in Icarus', () async {
    if (!SimCompare.canRunIcarus(buildOnly: true)) {
      return;
    }
    final code = _smallQcCode();
    final crc = CrcConfiguration(
      polynomial: BinaryPolynomial.fromExponents(const [2, 1, 0]),
    );
    final layout = StorageLdpcPageLayout(
      code: code,
      pageDataBits: 10,
      outerCheckBitsPerBlock: 2,
      encodedBitPermutation: PermutationDescriptor.blockInterleave(
        3,
        code.length,
      ),
    );
    final encoder = StorageLdpcPageEncoder(
      Logic(width: layout.pageDataBits),
      layout: layout,
      encoderImplementation: triangularQcLdpcEncoderFunctor,
      outerCheckFunctor: storageCrcOuterCheckFunctor(
        configuration: crc,
        dataWidth: layout.dataBitsPerBlock,
      ),
    );
    await _expectCompiles(encoder, 'page_encoder');
  });

  test('reliability monitor compiles in Icarus', () async {
    if (!SimCompare.canRunIcarus(buildOnly: true)) {
      return;
    }
    final upstream = ReadyValidInterface(_result('telemetry_input'));
    final downstream = ReadyValidInterface(_result('telemetry_output'));
    final monitor = StorageLdpcReliabilityMonitor(
      clk: Logic(),
      reset: Logic(),
      clear: Logic(),
      upstream: upstream,
      downstream: downstream,
      counterWidth: 16,
      refreshRetryThreshold: 2,
      refreshIterationThreshold: 4,
    );
    await _expectCompiles(monitor, 'reliability_monitor');
  });
}

Future<void> _expectCompiles(Module module, String fileStem) async {
  await module.build();
  final directory =
      Directory.systemTemp.createTempSync('rohd_hcl_storage_ldpc_');
  final sourcePath = '${directory.path}/$fileStem.sv';
  try {
    File(sourcePath).writeAsStringSync(module.dumpSystemVerilog());
    final result = Process.runSync(
      'iverilog',
      ['-g2012', '-tnull', sourcePath],
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  } finally {
    directory.deleteSync(recursive: true);
  }
}

QcLdpcCode _smallQcCode() => QcLdpcCode(
      baseMatrix: const [
        [0, 0, 0, -1],
        [0, 1, -1, 0],
      ],
      liftingSize: 3,
      parityBlockColumns: const [2, 3],
    );

StorageLdpcDecodeResult _result(String name) => StorageLdpcDecodeResult(
      requestIdWidth: 3,
      blockAddressWidth: 8,
      messageWidth: 6,
      codewordWidth: 12,
      syndromeWidth: 6,
      retryLevelWidth: 2,
      iterationWidth: 3,
      name: name,
    );
