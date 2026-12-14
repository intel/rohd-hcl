// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// storage_ldpc_retry_controller_test.dart
// Tests for storage-oriented LDPC soft-read retry coordination.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_min_sum_decoder.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ready_valid_ldpc_decoder.dart';
import 'package:rohd_hcl/src/error_control/ldpc/storage_ldpc_retry_controller.dart';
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

  test('decodes a typed level-zero soft read and retains the result', () async {
    final fixture = _RetryFixture(typedSamples: true);
    await fixture.buildAndReset();
    final decoder = fixture.controller.subModules
        .whereType<ReadyValidLdpcMinSumDecoder>()
        .single;
    expect(
        decoder.upstream.data.data, isA<TypedLogicArray<Logic, LogicValue>>());
    final message = BigInt.from(0x15);
    final codeword = fixture.code.encode(message);

    await fixture.sendRequest(requestId: 3, blockAddress: 0x52);
    await fixture.waitForMediaRequest();
    expect(fixture.mediaRequests.data.requestId.value.toInt(), 3);
    expect(fixture.mediaRequests.data.blockAddress.value.toInt(), 0x52);
    expect(fixture.mediaRequests.data.retryLevel.value.toInt(), 0);
    final retainedRequest = fixture.mediaRequests.data.value;
    await fixture.clk.nextPosedge;
    expect(fixture.mediaRequests.valid.value, LogicValue.one);
    expect(fixture.mediaRequests.data.value, retainedRequest);

    await fixture.acceptMediaRequest();
    await fixture.sendSoftResponse(
      requestId: 3,
      retryLevel: 0,
      codeword: codeword,
    );
    await fixture.waitForResult();
    final retainedResult = fixture.results.data.value;
    await fixture.clk.nextPosedge;

    expect(fixture.results.valid.value, LogicValue.one);
    expect(fixture.results.data.value, retainedResult);
    expect(fixture.results.data.requestId.value.toInt(), 3);
    expect(fixture.results.data.blockAddress.value.toInt(), 0x52);
    expect(fixture.results.data.message.value.toBigInt(), message);
    expect(fixture.results.data.codeword.value.toBigInt(), codeword);
    expect(fixture.results.data.retryLevelUsed.value.toInt(), 0);
    expect(fixture.results.data.retried.value, LogicValue.zero);
    expect(fixture.results.data.corrected.value, LogicValue.zero);
    expect(fixture.results.data.uncorrectable.value, LogicValue.zero);
    expect(fixture.results.data.mediaFailure.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('rejects a same-width typed vector with the wrong sample geometry', () {
    expect(() => _RetryFixture(typedSamples: true, singleSample: true),
        throwsArgumentError);
  });

  test('rejects a rank-two media LLR array', () {
    expect(
      () => StorageLdpcSoftReadResponse.typed(
        TypedLogicArray(
          [2, 6],
          ({name}) => Logic(name: name, width: 5),
          valueCodec: LogicValueCodec.logicValue,
        ),
        requestIdWidth: 3,
        retryLevelWidth: 1,
      ),
      throwsArgumentError,
    );
  });

  test('bridges typed media samples to a packed-only custom decoder', () async {
    final fixture = _RetryFixture(typedSamples: true, packedDecoder: true);
    await fixture.controller.build();
    final decoder = fixture.controller.subModules
        .whereType<ReadyValidLdpcMinSumDecoder>()
        .single;
    expect(decoder.upstream.data.data,
        isNot(isA<TypedLogicArray<Logic, LogicValue>>()));
  });

  test('requests a complete replacement vector after decoder failure',
      () async {
    final fixture = _RetryFixture(maxIterations: 1);
    await fixture.buildAndReset();
    final message = BigInt.from(0x2d);
    final codeword = fixture.code.encode(message);
    final failedRead = codeword ^ (BigInt.one << 0) ^ (BigInt.one << 1);

    await fixture.sendRequest(requestId: 5, blockAddress: 0x31);
    await fixture.waitForMediaRequest();
    await fixture.acceptMediaRequest();
    await fixture.sendSoftResponse(
      requestId: 5,
      retryLevel: 0,
      codeword: failedRead,
    );

    await fixture.waitForMediaRequest();
    expect(fixture.mediaRequests.data.retryLevel.value.toInt(), 1);
    expect(fixture.controller.retryIssued.value, LogicValue.one);
    await fixture.acceptMediaRequest();
    await fixture.sendSoftResponse(
      requestId: 5,
      retryLevel: 1,
      codeword: codeword,
    );
    await fixture.waitForResult();

    expect(fixture.results.data.message.value.toBigInt(), message);
    expect(fixture.results.data.codeword.value.toBigInt(), codeword);
    expect(fixture.results.data.retryLevelUsed.value.toInt(), 1);
    expect(fixture.results.data.retried.value, LogicValue.one);
    expect(fixture.results.data.uncorrectable.value, LogicValue.zero);
    expect(fixture.results.data.mediaFailure.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('reports terminal media failure after exhausting retries', () async {
    final fixture = _RetryFixture(maxRetries: 1);
    await fixture.buildAndReset();

    await fixture.sendRequest(requestId: 2, blockAddress: 0x66);
    for (var level = 0; level <= fixture.maxRetries; level++) {
      await fixture.waitForMediaRequest();
      expect(fixture.mediaRequests.data.retryLevel.value.toInt(), level);
      await fixture.acceptMediaRequest();
      await fixture.sendSoftResponse(
        requestId: 2,
        retryLevel: level,
        codeword: BigInt.zero,
        mediaError: true,
      );
    }
    await fixture.waitForResult();

    expect(fixture.results.data.retryLevelUsed.value.toInt(), 1);
    expect(fixture.results.data.retried.value, LogicValue.one);
    expect(fixture.results.data.uncorrectable.value, LogicValue.one);
    expect(fixture.results.data.mediaFailure.value, LogicValue.one);
    expect(fixture.results.data.message.value.toBigInt(), BigInt.zero);
    await Simulator.endSimulation();
  });

  test('flags and rejects an unexpected soft-read response', () async {
    final fixture = _RetryFixture();
    await fixture.buildAndReset();
    final codeword = fixture.code.encode(BigInt.from(0x15));

    await fixture.sendRequest(requestId: 7, blockAddress: 0x12);
    await fixture.waitForMediaRequest();
    await fixture.acceptMediaRequest();
    await fixture.sendSoftResponse(
      requestId: 6,
      retryLevel: 0,
      codeword: codeword,
    );

    expect(fixture.controller.protocolError.value, LogicValue.one);
    expect(fixture.results.valid.value, LogicValue.zero);
    await fixture.clk.nextPosedge;
    expect(fixture.controller.protocolError.value, LogicValue.zero);

    await fixture.sendSoftResponse(
      requestId: 7,
      retryLevel: 0,
      codeword: codeword,
    );
    await fixture.waitForResult();
    expect(fixture.results.data.requestId.value.toInt(), 7);
    await Simulator.endSimulation();
  });

  test('generates a retry controller around the selected decoder', () async {
    final fixture = _RetryFixture();
    await fixture.controller.build();

    final systemVerilog = fixture.controller.dumpSystemVerilog();
    expect(systemVerilog, contains('module StorageLdpcRetryController_'));
    expect(systemVerilog, contains('module ReadyValidLdpcMinSumDecoder_'));
  });
}

class _RetryFixture {
  final int maxRetries;
  final int maxIterations;
  final int llrWidth = 5;
  final int requestIdWidth = 3;
  final int blockAddressWidth = 8;
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic();
  late final QcLdpcCode code;
  late final int retryLevelWidth;
  late final int iterationWidth;
  late final ReadyValidInterface<StorageLdpcDecodeRequest> requests;
  late final ReadyValidInterface<StorageLdpcReadRequest> mediaRequests;
  late final ReadyValidInterface<StorageLdpcSoftReadResponse> softResponses;
  late final ReadyValidInterface<StorageLdpcDecodeResult> results;
  late final StorageLdpcRetryController controller;

  _RetryFixture({
    this.maxRetries = 2,
    this.maxIterations = 4,
    bool typedSamples = false,
    bool singleSample = false,
    bool packedDecoder = false,
  }) {
    code = QcLdpcCode(
      baseMatrix: const [
        [0, 0, 0, -1],
        [0, 1, -1, 0],
      ],
      liftingSize: 3,
      parityBlockColumns: const [2, 3],
    );
    retryLevelWidth = max(1, (maxRetries + 1).log2Ceil);
    iterationWidth = max(1, (maxIterations + 1).log2Ceil);
    requests = ReadyValidInterface(
      StorageLdpcDecodeRequest(
        requestIdWidth: requestIdWidth,
        blockAddressWidth: blockAddressWidth,
      ),
    );
    mediaRequests = ReadyValidInterface(
      StorageLdpcReadRequest(
        requestIdWidth: requestIdWidth,
        blockAddressWidth: blockAddressWidth,
        retryLevelWidth: retryLevelWidth,
      ),
    );
    final sampleCount = singleSample ? 1 : code.length;
    softResponses = ReadyValidInterface(typedSamples
        ? StorageLdpcSoftReadResponse.typed(
            TypedLogicArray(
              [sampleCount],
              ({name}) => Logic(
                  name: name, width: code.length * llrWidth ~/ sampleCount),
              valueCodec: LogicValueCodec.logicValue,
            ),
            requestIdWidth: requestIdWidth,
            retryLevelWidth: retryLevelWidth,
          )
        : StorageLdpcSoftReadResponse(
            requestIdWidth: requestIdWidth,
            retryLevelWidth: retryLevelWidth,
            llrVectorWidth: code.length * llrWidth,
          ));
    results = ReadyValidInterface(
      StorageLdpcDecodeResult(
        requestIdWidth: requestIdWidth,
        blockAddressWidth: blockAddressWidth,
        messageWidth: code.messageBits,
        codewordWidth: code.length,
        syndromeWidth: code.parityBits,
        retryLevelWidth: retryLevelWidth,
        iterationWidth: iterationWidth,
      ),
    );
    final builtIn = readyValidFloodingMinSumLdpcDecoderFunctor(
      maxIterations: maxIterations,
    );
    controller = StorageLdpcRetryController(
      clk: clk,
      reset: reset,
      code: code,
      llrWidth: llrWidth,
      maxRetries: maxRetries,
      requestIdWidth: requestIdWidth,
      blockAddressWidth: blockAddressWidth,
      decoderFunctor: packedDecoder
          ? ReadyValidLdpcDecoderFunctor(
              identity: builtIn.identity,
              contract: builtIn.contract,
              build: builtIn.call,
            )
          : builtIn,
      requests: requests,
      mediaRequests: mediaRequests,
      softResponses: softResponses,
      results: results,
    );
  }

  Future<void> buildAndReset() async {
    await controller.build();
    unawaited(Simulator.run());
    reset.inject(1);
    requests.valid.inject(0);
    requests.data.requestId.inject(0);
    requests.data.blockAddress.inject(0);
    mediaRequests.ready.inject(0);
    softResponses.valid.inject(0);
    softResponses.data.requestId.inject(0);
    softResponses.data.retryLevel.inject(0);
    _injectLlrs(BigInt.zero);
    softResponses.data.mediaError.inject(0);
    results.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
  }

  Future<void> sendRequest({
    required int requestId,
    required int blockAddress,
  }) async {
    requests.data.requestId.inject(requestId);
    requests.data.blockAddress.inject(blockAddress);
    requests.valid.inject(1);
    while (requests.ready.value != LogicValue.one) {
      await clk.nextNegedge;
    }
    await clk.nextPosedge;
    requests.valid.inject(0);
  }

  Future<void> waitForMediaRequest() async {
    for (var cycle = 0; cycle < 30; cycle++) {
      await clk.nextNegedge;
      if (mediaRequests.valid.value == LogicValue.one) {
        return;
      }
    }
    fail('The controller did not issue a media request.');
  }

  Future<void> acceptMediaRequest() async {
    mediaRequests.ready.inject(1);
    await clk.nextPosedge;
    mediaRequests.ready.inject(0);
  }

  Future<void> sendSoftResponse({
    required int requestId,
    required int retryLevel,
    required BigInt codeword,
    bool mediaError = false,
  }) async {
    softResponses.data.requestId.inject(requestId);
    softResponses.data.retryLevel.inject(retryLevel);
    _injectLlrs(_packLlrs(codeword, code.length, llrWidth));
    softResponses.data.mediaError.inject(mediaError ? 1 : 0);
    softResponses.valid.inject(1);
    while (softResponses.ready.value != LogicValue.one) {
      await clk.nextNegedge;
    }
    await clk.nextPosedge;
    softResponses.valid.inject(0);
    await clk.nextNegedge;
  }

  void _injectLlrs(BigInt packed) {
    final llrs = softResponses.data.llrs;
    if (llrs == null) {
      softResponses.data.logLikelihoodRatios.inject(packed);
      return;
    }
    for (final (index, sample) in llrs.arrayElements.indexed) {
      sample.inject((packed >> (index * llrWidth)).toUnsigned(llrWidth));
    }
  }

  Future<void> waitForResult() async {
    for (var cycle = 0; cycle < 100; cycle++) {
      if (results.valid.value == LogicValue.one) {
        return;
      }
      await clk.nextNegedge;
    }
    fail('The controller did not produce a result.');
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
