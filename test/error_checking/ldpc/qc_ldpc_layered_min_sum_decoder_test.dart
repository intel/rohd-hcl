// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// qc_ldpc_layered_min_sum_decoder_test.dart
// Tests for the partially parallel layered QC-LDPC decoder.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/error_control/ldpc/qc_ldpc_layered_min_sum_decoder.dart';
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

  test('returns a clean codeword without traversing the schedule', () async {
    final fixture = _LayeredDecoderFixture();
    await fixture.buildAndReset();
    final message = BigInt.from(0x15);
    final codeword = fixture.code.encode(message);

    await fixture.send(codeword);
    await fixture.waitForOutput();

    expect(fixture.downstream.data.data.value.toBigInt(), message);
    expect(fixture.decoder.decodedCodeword.value.toBigInt(), codeword);
    expect(fixture.decoder.status.errorDetected.value, LogicValue.zero);
    expect(fixture.decoder.status.iterationCount.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('matches layered software decoding for every single-bit error',
      () async {
    final fixture = _LayeredDecoderFixture();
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
      await fixture.acceptOutput();
    }
    await Simulator.endSimulation();
  });

  test('matches normalized offset layered decoding', () async {
    final fixture = _LayeredDecoderFixture(
      normalizationNumerator: 3,
      normalizationShift: 2,
      offset: 1,
    );
    await fixture.buildAndReset();
    final message = BigInt.from(0x2d);
    final codeword = fixture.code.encode(message);
    final received = codeword ^ (BigInt.one << 4);
    final reference = fixture.code.decodeLayeredMinSum(
      _llrValues(received, fixture.code.length),
      llrWidth: fixture.llrWidth,
      maxIterations: fixture.maxIterations,
      normalizationNumerator: fixture.normalizationNumerator,
      normalizationShift: fixture.normalizationShift,
      offset: fixture.offset,
    );

    await fixture.send(received);
    await fixture.waitForOutput();

    expect(
      fixture.decoder.decodedCodeword.value.toBigInt(),
      reference.codeword,
    );
    expect(
      fixture.decoder.syndrome.value.toBigInt(),
      reference.syndrome,
    );
    expect(
      fixture.decoder.status.iterationCount.value.toInt(),
      reference.iterationsUsed,
    );
    await Simulator.endSimulation();
  });

  test('advances one conflict-free schedule step per busy cycle', () async {
    final fixture = _LayeredDecoderFixture(maxIterations: 1);
    await fixture.buildAndReset();
    final codeword = fixture.code.encode(BigInt.from(0x2d));
    final received = codeword ^ (BigInt.one << 0) ^ (BigInt.one << 1);

    await fixture.send(received);
    final observedSteps = <int>[];
    while (fixture.decoder.busy.value == LogicValue.one) {
      observedSteps.add(fixture.decoder.scheduleStep.value.toInt());
      await fixture.clk.nextNegedge;
    }

    expect(
      observedSteps,
      List.generate(fixture.schedule.stepCount, (index) => index),
    );
    expect(fixture.downstream.valid.value, LogicValue.one);
    expect(fixture.decoder.status.iterationCount.value.toInt(), 1);
    await Simulator.endSimulation();
  });

  test('layered decoder functor advertises and builds the QC backend',
      () async {
    final fixture = _LayeredDecoderFixture();
    final upstream = ReadyValidCodecInterface(
      Logic(
        width: fixture.code.length * fixture.llrWidth,
        name: 'functorLlrs',
      ),
    );
    final downstream = ReadyValidCodecInterface(
      Logic(width: fixture.code.messageBits, name: 'functorMessage'),
    );
    final functor = readyValidLayeredMinSumLdpcDecoderFunctor(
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
      name: 'selectedLayeredDecoder',
    );

    expect(functor.contract.schedule, LdpcDecoderScheduleKind.layered);
    expect(functor.contract.checkParallelism, 3);
    expect(decoder.decoderContract.schedule, functor.contract.schedule);
    await (decoder as Module).build();
  });

  test('generates synthesizable partially parallel decoder structure',
      () async {
    final fixture = _LayeredDecoderFixture();
    await fixture.decoder.build();

    final systemVerilog = fixture.decoder.dumpSystemVerilog();
    expect(
      systemVerilog,
      contains(
          'module ReadyValidQcLdpcLayeredMinSumDecoder_N12_K6_Z3_P3_Q5_I8'),
    );
    expect(systemVerilog, contains('module LdpcMinSumCheckNode_N3_Q5'));
  });
}

class _LayeredDecoderFixture {
  final int maxIterations;
  final int normalizationNumerator;
  final int normalizationShift;
  final int offset;
  final int llrWidth = 5;
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic();
  late final QcLdpcCode code;
  late final QcLdpcLayerSchedule schedule;
  late final ReadyValidCodecInterface<Logic> upstream;
  late final ReadyValidCodecInterface<Logic> downstream;
  late final ReadyValidQcLdpcLayeredMinSumDecoder decoder;

  _LayeredDecoderFixture({
    this.maxIterations = 8,
    this.normalizationNumerator = 1,
    this.normalizationShift = 0,
    this.offset = 0,
  }) {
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
    decoder = ReadyValidQcLdpcLayeredMinSumDecoder(
      clk: clk,
      reset: reset,
      code: code,
      schedule: schedule,
      llrWidth: llrWidth,
      maxIterations: maxIterations,
      upstream: upstream,
      downstream: downstream,
      normalizationNumerator: normalizationNumerator,
      normalizationShift: normalizationShift,
      offset: offset,
    );
  }

  Future<void> buildAndReset() async {
    await decoder.build();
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
    await clk.nextNegedge;
  }

  Future<void> waitForOutput() async {
    final maximumCycles = maxIterations * schedule.stepCount + 3;
    for (var cycle = 0; cycle < maximumCycles; cycle++) {
      if (downstream.valid.value == LogicValue.one) {
        return;
      }
      await clk.nextNegedge;
    }
    fail('The layered LDPC decoder did not produce an output.');
  }

  Future<void> acceptOutput() async {
    downstream.ready.inject(1);
    await clk.nextPosedge;
    downstream.ready.inject(0);
  }
}

BigInt _packLlrs(BigInt codeword, int length, int width) {
  var packed = BigInt.zero;
  for (var bit = 0; bit < length; bit++) {
    final signed = ((codeword >> bit) & BigInt.one) == BigInt.zero
        ? BigInt.from(6)
        : BigInt.from(-6);
    packed |= signed.toUnsigned(width) << (bit * width);
  }
  return packed;
}

List<int> _llrValues(BigInt codeword, int length) => [
      for (var bit = 0; bit < length; bit++)
        if (((codeword >> bit) & BigInt.one) == BigInt.zero) 6 else -6,
    ];
