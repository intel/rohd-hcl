// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ldpc_min_sum_decoder_test.dart
// Tests for iterative soft-decision LDPC min-sum decoding.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_decoder.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_min_sum_decoder.dart';
import 'package:rohd_hcl/src/error_control/ldpc/qc_ldpc_layered_min_sum_decoder.dart';
import 'package:rohd_hcl/src/error_control/ldpc/qc_ldpc_memory_layered_min_sum_decoder.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_codec.dart';
import 'package:rohd_hcl/src/static_or_runtime_control.dart';
import 'package:test/test.dart';

void main() {
  setUp(() async {
    await Simulator.reset();
  });

  tearDown(() async {
    await Simulator.reset();
  });

  test('returns a clean codeword without running an iteration', () async {
    final fixture = _LdpcDecoderFixture();
    await fixture.buildAndReset();
    final message = BigInt.from(0x15);
    final codeword = fixture.code.encode(message);

    await fixture.send(codeword);
    await fixture.waitForOutput();

    expect(fixture.downstream.data.data.value.toBigInt(), message);
    expect(fixture.decoder.decodedCodeword.value.toBigInt(), codeword);
    expect(fixture.decoder.syndrome.value.toBigInt(), BigInt.zero);
    expect(fixture.decoder.status.errorDetected.value, LogicValue.zero);
    expect(fixture.decoder.status.corrected.value, LogicValue.zero);
    expect(fixture.decoder.status.uncorrectable.value, LogicValue.zero);
    expect(fixture.decoder.status.iterationCount.value.toInt(), 0);
    await Simulator.endSimulation();
  });

  test('corrects a single error and holds the result under backpressure',
      () async {
    final fixture = _LdpcDecoderFixture();
    await fixture.buildAndReset();
    final message = BigInt.from(0x2d);
    final codeword = fixture.code.encode(message);

    await fixture.send(codeword ^ (BigInt.one << 5));
    await fixture.waitForOutput();
    final retainedMessage = fixture.downstream.data.data.value;
    final retainedCodeword = fixture.decoder.decodedCodeword.value;
    final retainedStatus = fixture.decoder.status.value;
    await fixture.clk.nextPosedge;
    await fixture.clk.nextPosedge;

    expect(fixture.downstream.valid.value, LogicValue.one);
    expect(fixture.downstream.data.data.value, retainedMessage);
    expect(fixture.decoder.decodedCodeword.value, retainedCodeword);
    expect(fixture.decoder.status.value, retainedStatus);
    expect(fixture.downstream.data.data.value.toBigInt(), message);
    expect(fixture.decoder.decodedCodeword.value.toBigInt(), codeword);
    expect(fixture.decoder.syndrome.value.toBigInt(), BigInt.zero);
    expect(fixture.decoder.status.errorDetected.value, LogicValue.one);
    expect(fixture.decoder.status.corrected.value, LogicValue.one);
    expect(fixture.decoder.status.uncorrectable.value, LogicValue.zero);
    expect(
      fixture.decoder.status.iterationCount.value.toInt(),
      greaterThan(0),
    );
    await fixture.acceptOutput();
    await Simulator.endSimulation();
  });

  test('matches the software model for every single-bit error', () async {
    final fixture = _LdpcDecoderFixture();
    await fixture.buildAndReset();
    final message = BigInt.from(0x2d);
    final codeword = fixture.code.encode(message);

    for (var errorBit = 0; errorBit < fixture.code.length; errorBit++) {
      final received = codeword ^ (BigInt.one << errorBit);
      final reference = fixture.code.decodeMinSum(
        _llrValues(received, fixture.code.length),
        llrWidth: 5,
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

  test('reports failure when the iteration budget is exhausted', () async {
    final fixture = _LdpcDecoderFixture(maxIterations: 1);
    await fixture.buildAndReset();
    final codeword = fixture.code.encode(BigInt.from(0x2d));

    await fixture.send(
      codeword ^ (BigInt.one << 0) ^ (BigInt.one << 1),
    );
    await fixture.waitForOutput();

    expect(fixture.decoder.syndrome.value.toBigInt(), isNot(BigInt.zero));
    expect(fixture.decoder.status.errorDetected.value, LogicValue.one);
    expect(fixture.decoder.status.corrected.value, LogicValue.zero);
    expect(fixture.decoder.status.uncorrectable.value, LogicValue.one);
    expect(fixture.decoder.status.iterationCount.value.toInt(), 1);
    await Simulator.endSimulation();
  });

  test('matches normalized offset min-sum reference decoding', () async {
    final fixture = _LdpcDecoderFixture(
      normalizationNumerator: 3,
      normalizationShift: 2,
      offset: 1,
    );
    await fixture.buildAndReset();
    final message = BigInt.from(0x2d);
    final codeword = fixture.code.encode(message);
    final received = codeword ^ (BigInt.one << 1);
    final reference = fixture.code.decodeMinSum(
      _llrValues(received, fixture.code.length),
      llrWidth: 5,
      maxIterations: fixture.maxIterations,
      normalizationNumerator: fixture.normalizationNumerator,
      normalizationShift: fixture.normalizationShift,
      offset: fixture.offset,
    );

    await fixture.send(received);
    await fixture.waitForOutput();

    expect(reference.converged, isTrue);
    expect(
        fixture.decoder.decodedCodeword.value.toBigInt(), reference.codeword);
    expect(fixture.downstream.data.data.value.toBigInt(), reference.message);
    expect(
      fixture.decoder.status.iterationCount.value.toInt(),
      reference.iterationsUsed,
    );
    await Simulator.endSimulation();
  });

  test('generates synthesizable iterative decoder structure', () async {
    final fixture = _LdpcDecoderFixture(
      normalizationNumerator: 3,
      normalizationShift: 2,
      offset: 1,
    );
    await fixture.decoder.build();

    final systemVerilog = fixture.decoder.dumpSystemVerilog();
    expect(systemVerilog, contains('module LdpcMinSumDecoder_N12_K6_Q5_I8'));
    expect(systemVerilog, contains('module BinaryLinearTransform_'));
  });

  test('decoder functor advertises and builds flooding min-sum', () async {
    final fixture = _LdpcDecoderFixture();
    final upstream = ReadyValidCodecInterface(
      Logic(width: fixture.code.length * 5, name: 'functorLlrs'),
    );
    final downstream = ReadyValidCodecInterface(
      Logic(width: fixture.code.messageBits, name: 'functorMessage'),
    );
    final functor = floodingMinSumLdpcDecoderFunctor(
      maxIterations: fixture.maxIterations,
      normalizationNumerator: 3,
      normalizationShift: 2,
      offset: 1,
    );
    final decoder = functor(
      clk: fixture.clk,
      reset: fixture.reset,
      code: fixture.code,
      llrWidth: 5,
      upstream: upstream,
      downstream: downstream,
      name: 'selectedDecoder',
    );

    expect(functor.identity, 'floodingMinSum_I8_A3S2_O1');
    expect(
      functor.contract.schedule,
      LdpcDecoderScheduleKind.flooding,
    );
    expect(
      functor.contract.stateStorage,
      LdpcDecoderStateStorageKind.registers,
    );
    expect(functor.contract.supportsNormalization, isTrue);
    expect(decoder.decoderContract.schedule, functor.contract.schedule);
    expect(
      decoder.decoderContract.maximumIterations,
      functor.contract.maximumIterations,
    );
    await (decoder as Module).build();
  });

  for (final (label, functor) in [
    ('flooding', floodingMinSumLdpcDecoderFunctor(maxIterations: 8)),
    (
      'layered',
      layeredMinSumLdpcDecoderFunctor(parallelism: 3, maxIterations: 8),
    ),
    (
      'memory-backed layered',
      memoryLayeredMinSumLdpcDecoderFunctor(parallelism: 3, maxIterations: 8),
    ),
  ]) {
    test('$label functor preserves typed samples and holds a typed result',
        () async {
      final code = _createCode();
      const llrWidth = 5;
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic()..put(1);
      final upstream = ReadyValidCodecInterface(_samples(code.length, llrWidth))
        ..valid.put(0);
      final downstream = ReadyValidCodecInterface(_Message())..ready.put(0);
      final decoder = functor.buildTyped(
        clk: clk,
        reset: reset,
        code: code,
        llrWidth: llrWidth,
        upstream: upstream,
        downstream: downstream,
        name: 'typedDecoder',
      );
      final module = decoder as Module;
      await module.build();

      final message = BigInt.from(0x2d);
      final codeword = code.encode(message);
      final llrs = _llrValues(codeword ^ (BigInt.one << 5), code.length);
      unawaited(Simulator.run());
      await clk.nextPosedge;
      reset.inject(0);
      for (final (index, sample) in upstream.data.data.arrayElements.indexed) {
        sample.inject(llrs[index].toUnsigned(llrWidth));
      }
      upstream.data.start.inject(1);
      upstream.data.last.inject(1);
      upstream.valid.inject(1);
      await clk.nextNegedge;
      expect(upstream.ready.value, LogicValue.one);
      expect(decoder.upstream.data.data.arrayElements[5].value.toInt(),
          llrs[5].toUnsigned(llrWidth));
      await clk.nextPosedge;
      upstream.valid.inject(0);

      for (var cycle = 0; cycle < 128; cycle++) {
        await clk.nextNegedge;
        if (downstream.valid.value == LogicValue.one) {
          break;
        }
      }
      expect(downstream.valid.value, LogicValue.one);
      expect(decoder.status.corrected.value, LogicValue.one);
      expect(decoder.decodedCodeword.value.toBigInt(), codeword);
      final result = decoder.downstream.data.data;
      expect(result.low.value.toInt(), 5);
      expect(result.high.value.toInt(), 5);
      expect(upstream.ready.value, LogicValue.zero);
      final keptStatus = decoder.status.value;
      await clk.nextPosedge;
      expect(downstream.valid.value, LogicValue.one);
      expect(result.value.toBigInt(), message);
      expect(decoder.status.value, keptStatus);
      expect(downstream.data.start.value, LogicValue.one);
      expect(downstream.data.last.value, LogicValue.one);
      downstream.ready.inject(1);
      await clk.nextPosedge;
      await clk.nextNegedge;
      expect(downstream.valid.value, LogicValue.zero);
      await Simulator.endSimulation();
    });
  }

  for (final (label, functor) in [
    ('flooding', floodingMinSumLdpcDecoderCoreFunctor(maxIterations: 8)),
    (
      'layered',
      layeredMinSumLdpcDecoderCoreFunctor(parallelism: 3, maxIterations: 8),
    ),
    (
      'memory-backed layered',
      memoryLayeredMinSumLdpcDecoderCoreFunctor(
          parallelism: 3, maxIterations: 8),
    ),
  ]) {
    for (final retained in [false, true]) {
      test('$label core ${retained ? "retains" : "schedules"} typed results',
          () async {
        final code = _createCode();
        const llrWidth = 5;
        final clk = SimpleClockGenerator(10).clk;
        final reset = Logic()..put(1);
        final accept = Logic()..put(0);
        final consume = Logic()..put(0);
        final frame = CodecFrame(_samples(code.length, llrWidth));
        final decoder = functor.buildTyped(
          clk: clk,
          reset: reset,
          code: code,
          llrWidth: llrWidth,
          accept: accept,
          inputFrame: frame,
          resultSchema: CodecFrame(_Message()),
          consumeResult: retained
              ? StaticOrRuntimeParameter.runtime(consume, name: 'consumeResult')
              : null,
          name: 'typedCore',
        );
        await decoder.build();
        expect(decoder.inputs.containsKey('consumeResult'), retained);
        unawaited(Simulator.run());
        await clk.nextPosedge;
        reset.inject(0);
        final message = BigInt.from(0x2d);
        final codeword = code.encode(message);
        final llrs = _llrValues(codeword ^ (BigInt.one << 5), code.length);
        for (final (index, sample) in frame.data.arrayElements.indexed) {
          sample.inject(llrs[index].toUnsigned(llrWidth));
        }
        frame.start.inject(1);
        frame.last.inject(1);
        accept.inject(1);
        await clk.nextPosedge;
        await clk.nextNegedge;
        expect(decoder.canAccept.value, LogicValue.zero);
        expect(decoder.inputFrame.data.arrayElements[5].value.toInt(),
            llrs[5].toUnsigned(llrWidth));

        // A different offer during processing must not replace the block.
        for (final sample in frame.data.arrayElements) {
          sample.inject(7);
        }
        frame.start.inject(0);
        await clk.nextPosedge;
        accept.inject(0);
        for (var cycle = 0; cycle < 128; cycle++) {
          await clk.nextNegedge;
          if (decoder.resultValid.value == LogicValue.one) {
            break;
          }
        }
        expect(decoder.resultValid.value, LogicValue.one);
        expect(decoder.decodedCodeword.value.toBigInt(), codeword);
        expect(decoder.syndrome.value.toInt(), 0);
        expect(decoder.result.data.low.value.toInt(), 5);
        expect(decoder.result.data.high.value.toInt(), 5);
        expect(decoder.status.corrected.value, LogicValue.one);
        expect(decoder.result.start.value, LogicValue.one);
        expect(decoder.result.last.value, LogicValue.one);
        final keptStatus = decoder.status.value;
        await clk.nextPosedge;
        expect(decoder.resultValid.value,
            retained ? LogicValue.one : LogicValue.zero);
        if (retained) {
          expect(decoder.status.value, keptStatus);
          expect(decoder.result.data.value.toBigInt(), message);
          expect(decoder.canAccept.value, LogicValue.zero);
          consume.inject(1);
          accept.inject(1);
          await clk.nextNegedge;
          expect(decoder.canAccept.value, LogicValue.one);
          await clk.nextPosedge;
          accept.inject(0);
          expect(decoder.resultValid.value, LogicValue.one);
          expect(decoder.result.data.value.toInt(), 0);
          expect(decoder.status.iterationCount.value.toInt(), 0);
        }
        reset.inject(1);
        await clk.nextPosedge;
        expect(decoder.resultValid.value, LogicValue.zero);
        expect(decoder.busy.value, LogicValue.zero);
        await Simulator.endSimulation();
      });
    }
  }

  test('core validates sample geometry and action controls', () {
    final code = _createCode();
    final functor = floodingMinSumLdpcDecoderCoreFunctor(maxIterations: 1);
    for (final invalid in ['geometry', 'accept', 'consume']) {
      expect(
        () => functor.buildTyped(
          clk: Logic(),
          reset: Logic(),
          code: code,
          llrWidth: 5,
          accept: Logic(width: invalid == 'accept' ? 2 : 1),
          inputFrame: CodecFrame(invalid == 'geometry'
              ? _samples(code.length ~/ 2, 10)
              : _samples(code.length, 5)),
          resultSchema: CodecFrame(_Message()),
          consumeResult: invalid == 'consume'
              ? StaticOrRuntimeParameter.staticValue(value: false)
              : null,
          name: 'invalidCore',
        ),
        throwsArgumentError,
        reason: invalid,
      );
    }
  });

  test('typed decoder rejects an equal-width array with the wrong geometry',
      () {
    final code = _createCode();
    final functor = floodingMinSumLdpcDecoderFunctor(maxIterations: 1);
    expect(
      () => functor.buildTyped(
        clk: Logic(),
        reset: Logic(),
        code: code,
        llrWidth: 5,
        upstream: ReadyValidCodecInterface(_samples(code.length ~/ 2, 10)),
        downstream: ReadyValidCodecInterface(_Message()),
        name: 'wrongLlrGeometry',
      ),
      throwsArgumentError,
    );
  });
}

TypedLogicArray<Logic, LogicValue> _samples(int count, int width) =>
    TypedLogicArray(
      [count],
      ({name}) => Logic(name: name, width: width),
      valueCodec: LogicValueCodec.logicValue,
    );

class _Message extends LogicStructure {
  Logic get low => elements[0];
  Logic get high => elements[1];

  _Message({String name = 'message'})
      : super([Logic(name: 'low', width: 3), Logic(name: 'high', width: 3)],
            name: name);

  @override
  _Message clone({String? name}) => _Message(name: name ?? this.name);
}

QcLdpcCode _createCode() => QcLdpcCode(
      baseMatrix: const [
        [0, 0, 0, -1],
        [0, 1, -1, 0],
      ],
      liftingSize: 3,
      parityBlockColumns: const [2, 3],
    );

class _LdpcDecoderFixture {
  final int maxIterations;
  final int normalizationNumerator;
  final int normalizationShift;
  final int offset;
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic();
  late final QcLdpcCode code;
  late final ReadyValidCodecInterface<Logic> upstream;
  late final ReadyValidCodecInterface<Logic> downstream;
  late final LdpcMinSumDecoder decoder;

  _LdpcDecoderFixture({
    this.maxIterations = 8,
    this.normalizationNumerator = 1,
    this.normalizationShift = 0,
    this.offset = 0,
  }) {
    code = _createCode();
    upstream = ReadyValidCodecInterface(
      Logic(width: code.length * 5, name: 'receivedLlrs'),
    );
    downstream = ReadyValidCodecInterface(
      Logic(width: code.messageBits, name: 'decodedMessage'),
    );
    decoder = LdpcMinSumDecoder(
      clk: clk,
      reset: reset,
      code: code,
      llrWidth: 5,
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
    upstream.data.data.inject(_packLlrs(received, code.length, 5));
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
    for (var cycle = 0; cycle < maxIterations + 3; cycle++) {
      await clk.nextNegedge;
      if (downstream.valid.value == LogicValue.one) {
        return;
      }
    }
    fail('The LDPC decoder did not produce an output.');
  }

  Future<void> acceptOutput() async {
    downstream.ready.inject(1);
    await clk.nextPosedge;
    downstream.ready.inject(0);
  }
}

BigInt _packLlrs(
  BigInt codeword,
  int length,
  int width, {
  int magnitude = 6,
}) {
  var packed = BigInt.zero;
  for (var bit = 0; bit < length; bit++) {
    final signed = ((codeword >> bit) & BigInt.one) == BigInt.zero
        ? BigInt.from(magnitude)
        : BigInt.from(-magnitude);
    packed |= signed.toUnsigned(width) << (bit * width);
  }
  return packed;
}

List<int> _llrValues(
  BigInt codeword,
  int length, {
  int magnitude = 6,
}) =>
    [
      for (var bit = 0; bit < length; bit++)
        _llrForBit(codeword, bit, magnitude),
    ];

int _llrForBit(BigInt codeword, int bit, int magnitude) =>
    ((codeword >> bit) & BigInt.one) == BigInt.zero ? magnitude : -magnitude;
