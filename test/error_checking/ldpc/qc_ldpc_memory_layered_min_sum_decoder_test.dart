// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// qc_ldpc_memory_layered_min_sum_decoder_test.dart
// Tests for the memory-backed layered QC-LDPC decoder.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/error_control/ldpc/qc_ldpc_memory_layered_min_sum_decoder.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ready_valid_ldpc_decoder.dart';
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

  test('returns a clean codeword without initializing state', () async {
    final fixture = _MemoryDecoderFixture();
    await fixture.buildAndReset();
    final message = BigInt.from(0x15);
    final codeword = fixture.code.encode(message);

    await fixture.send(codeword);
    await fixture.waitForOutput();

    expect(fixture.downstream.data.data.value.toBigInt(), message);
    expect(fixture.decoder.decodedCodeword.value.toBigInt(), codeword);
    expect(fixture.decoder.status.iterationCount.value.toInt(), 0);
    expect(fixture.decoder.stateWriteConflict.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('matches the layered oracle for every single-bit error', () async {
    final fixture = _MemoryDecoderFixture();
    await fixture.buildAndReset();
    final message = BigInt.from(0x2d);
    final codeword = fixture.code.encode(message);

    for (var errorBit = 0; errorBit < fixture.code.length; errorBit++) {
      final received = codeword ^ (BigInt.one << errorBit);
      final reference = fixture.code.decodeLayeredMinSum(
        _llrValues(received, fixture.code.length),
        llrWidth: fixture.llrWidth,
        maxIterations: fixture.maxIterations,
      );
      await fixture.send(received);
      await fixture.waitForOutput();

      expect(reference.converged, isTrue, reason: 'errorBit=$errorBit');
      expect(
        fixture.decoder.decodedCodeword.value.toBigInt(),
        reference.codeword,
        reason: 'errorBit=$errorBit',
      );
      expect(
        fixture.decoder.status.iterationCount.value.toInt(),
        reference.iterationsUsed,
        reason: 'errorBit=$errorBit',
      );
      expect(fixture.decoder.stateWriteConflict.value, LogicValue.zero);
      await fixture.acceptOutput();
    }
    await Simulator.endSimulation();
  });

  test('memory-backed functor advertises the synchronous state contract',
      () async {
    final fixture = _MemoryDecoderFixture();
    final upstream = ReadyValidCodecInterface(
      Logic(width: fixture.code.length * fixture.llrWidth),
    );
    final downstream = ReadyValidCodecInterface(
      Logic(width: fixture.code.messageBits),
    );
    final functor = readyValidMemoryLayeredMinSumLdpcDecoderFunctor(
      parallelism: fixture.schedule.parallelism,
      maxIterations: fixture.maxIterations,
    );
    final decoder = functor(
      clk: fixture.clk,
      reset: fixture.reset,
      code: fixture.code,
      llrWidth: fixture.llrWidth,
      upstream: upstream,
      downstream: downstream,
      name: 'functor_memory_decoder',
    );

    expect(
      functor.contract.stateStorage,
      LdpcDecoderStateStorageKind.synchronousMemory,
    );
    expect(functor.contract.schedule, LdpcDecoderScheduleKind.layered);
    expect(decoder.decoderContract.checkParallelism, 3);
    await (decoder as Module).build();
  });

  test('generates banked storage and partially parallel check engines',
      () async {
    final fixture = _MemoryDecoderFixture();
    await fixture.decoder.build();

    final systemVerilog = fixture.decoder.dumpSystemVerilog();
    expect(
      systemVerilog,
      contains('module ReadyValidQcLdpcMemoryLayeredMinSumDecoder_'),
    );
    expect(systemVerilog, contains('module QcLdpcBankedDecoderState_'));
    expect(systemVerilog, contains('module LdpcMinSumCheckNode_N3_Q5'));
  });
}

class _MemoryDecoderFixture {
  final int llrWidth = 5;
  final int maxIterations = 8;
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic();
  late final QcLdpcCode code;
  late final QcLdpcLayerSchedule schedule;
  late final ReadyValidCodecInterface<Logic> upstream;
  late final ReadyValidCodecInterface<Logic> downstream;
  late final ReadyValidQcLdpcMemoryLayeredMinSumDecoder decoder;

  _MemoryDecoderFixture() {
    code = QcLdpcCode(
      baseMatrix: const [
        [0, 0, 0, -1],
        [0, 1, -1, 0],
      ],
      liftingSize: 3,
      parityBlockColumns: const [2, 3],
    );
    schedule = QcLdpcLayerSchedule(code: code, parallelism: 3);
    upstream = ReadyValidCodecInterface(
      Logic(width: code.length * llrWidth, name: 'receivedLlrs'),
    );
    downstream = ReadyValidCodecInterface(
      Logic(width: code.messageBits, name: 'decodedMessage'),
    );
    decoder = ReadyValidQcLdpcMemoryLayeredMinSumDecoder(
      clk: clk,
      reset: reset,
      code: code,
      schedule: schedule,
      llrWidth: llrWidth,
      maxIterations: maxIterations,
      upstream: upstream,
      downstream: downstream,
    );
  }

  Future<void> buildAndReset() async {
    await decoder.build();
    Simulator.setMaxSimTime(20000);
    unawaited(Simulator.run());
    reset.inject(1);
    upstream.valid.inject(0);
    upstream.data.data.inject(0);
    upstream.data.start.inject(0);
    upstream.data.last.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
  }

  Future<void> send(BigInt received) async {
    upstream.data.data.inject(_packLlrs(received, code.length, llrWidth));
    upstream.data.start.inject(1);
    upstream.data.last.inject(1);
    upstream.valid.inject(1);
    while (upstream.ready.value != LogicValue.one) {
      await clk.nextNegedge;
    }
    await clk.nextPosedge;
    upstream.valid.inject(0);
  }

  Future<void> waitForOutput() async {
    while (downstream.valid.value != LogicValue.one) {
      await clk.nextNegedge;
    }
  }

  Future<void> acceptOutput() async {
    downstream.ready.inject(1);
    await clk.nextPosedge;
    downstream.ready.inject(0);
    await clk.nextNegedge;
  }
}

List<int> _llrValues(BigInt codeword, int length) => [
      for (var variable = 0; variable < length; variable++)
        if (((codeword >> variable) & BigInt.one) == BigInt.zero) 7 else -7,
    ];

BigInt _packLlrs(BigInt codeword, int length, int width) {
  var packed = BigInt.zero;
  final mask = (BigInt.one << width) - BigInt.one;
  final values = _llrValues(codeword, length);
  for (var variable = 0; variable < length; variable++) {
    packed |= (BigInt.from(values[variable]) & mask) << (variable * width);
  }
  return packed;
}
