// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// storage_ldpc_retry_controller.dart
// Read-retry coordination around a replaceable LDPC decoder.
//
// 2026 September 19
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_decoder.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_codec.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A host request to decode one persistent-storage codeword.
class StorageLdpcDecodeRequest extends LogicStructure {
  /// Caller-selected request identifier.
  Logic get requestId => elements[0];

  /// Media block or codeword address.
  Logic get blockAddress => elements[1];

  /// Width of [requestId].
  final int requestIdWidth;

  /// Width of [blockAddress].
  final int blockAddressWidth;

  /// Creates a storage decode request.
  StorageLdpcDecodeRequest({
    required this.requestIdWidth,
    required this.blockAddressWidth,
    String name = 'storage_ldpc_decode_request',
  }) : super(
          [
            Logic(name: 'requestId', width: requestIdWidth),
            Logic(name: 'blockAddress', width: blockAddressWidth),
          ],
          name: name,
        );

  StorageLdpcDecodeRequest._clone(
    LogicStructure original, {
    required this.requestIdWidth,
    required this.blockAddressWidth,
    required String name,
  }) : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name,
        );

  @override
  StorageLdpcDecodeRequest clone({String? name}) =>
      StorageLdpcDecodeRequest._clone(
        this,
        requestIdWidth: requestIdWidth,
        blockAddressWidth: blockAddressWidth,
        name: name ?? this.name,
      );
}

/// A media read command carrying the requested soft-read retry level.
class StorageLdpcReadRequest extends LogicStructure {
  /// Caller-selected request identifier.
  Logic get requestId => elements[0];

  /// Media block or codeword address.
  Logic get blockAddress => elements[1];

  /// Zero-based media soft-read level.
  Logic get retryLevel => elements[2];

  /// Width of [requestId].
  final int requestIdWidth;

  /// Width of [blockAddress].
  final int blockAddressWidth;

  /// Width of [retryLevel].
  final int retryLevelWidth;

  /// Creates a storage media-read request.
  StorageLdpcReadRequest({
    required this.requestIdWidth,
    required this.blockAddressWidth,
    required this.retryLevelWidth,
    String name = 'storage_ldpc_read_request',
  }) : super(
          [
            Logic(name: 'requestId', width: requestIdWidth),
            Logic(name: 'blockAddress', width: blockAddressWidth),
            Logic(name: 'retryLevel', width: retryLevelWidth),
          ],
          name: name,
        );

  StorageLdpcReadRequest._clone(
    LogicStructure original, {
    required this.requestIdWidth,
    required this.blockAddressWidth,
    required this.retryLevelWidth,
    required String name,
  }) : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name,
        );

  @override
  StorageLdpcReadRequest clone({String? name}) => StorageLdpcReadRequest._clone(
        this,
        requestIdWidth: requestIdWidth,
        blockAddressWidth: blockAddressWidth,
        retryLevelWidth: retryLevelWidth,
        name: name ?? this.name,
      );
}

/// One complete replacement soft-read vector returned by storage media.
class StorageLdpcSoftReadResponse extends LogicStructure {
  /// Request identifier copied from the corresponding read command.
  Logic get requestId => elements[0];

  /// Retry level copied from the corresponding read command.
  Logic get retryLevel => elements[1];

  /// Packed signed LLRs, least-significant variable first.
  Logic get logLikelihoodRatios => elements[2];

  /// Signed samples in variable order, when created with
  /// [StorageLdpcSoftReadResponse.typed].
  TypedLogicArray<Logic, LogicValue>? get llrs {
    final samples = logLikelihoodRatios;
    return samples is TypedLogicArray<Logic, LogicValue> ? samples : null;
  }

  /// High when the media could not provide this soft-read vector.
  Logic get mediaError => elements[3];

  /// Width of [requestId].
  final int requestIdWidth;

  /// Width of [retryLevel].
  final int retryLevelWidth;

  /// Width of [logLikelihoodRatios].
  int get llrVectorWidth => logLikelihoodRatios.width;

  /// Creates a complete soft-read response carrying packed bits.
  StorageLdpcSoftReadResponse({
    required int requestIdWidth,
    required int retryLevelWidth,
    required int llrVectorWidth,
    String name = 'storage_ldpc_soft_read_response',
  }) : this._(Logic(name: 'logLikelihoodRatios', width: llrVectorWidth),
            requestIdWidth: requestIdWidth,
            retryLevelWidth: retryLevelWidth,
            name: name);

  /// Creates a response with one two's-complement sample per code variable.
  ///
  /// [samples] specifies a detached one-dimensional array schema, with
  /// variable zero in its least-significant element.
  StorageLdpcSoftReadResponse.typed(
    TypedLogicArray<Logic, LogicValue> samples, {
    required int requestIdWidth,
    required int retryLevelWidth,
    String name = 'storage_ldpc_soft_read_response',
  }) : this._(cloneTypedPayload(samples, name: 'logLikelihoodRatios'),
            requestIdWidth: requestIdWidth,
            retryLevelWidth: retryLevelWidth,
            name: name);

  StorageLdpcSoftReadResponse._(
    Logic samples, {
    required this.requestIdWidth,
    required this.retryLevelWidth,
    required String name,
  }) : super(
          [
            Logic(name: 'requestId', width: requestIdWidth),
            Logic(name: 'retryLevel', width: retryLevelWidth),
            samples,
            Logic(name: 'mediaError'),
          ],
          name: name,
        ) {
    if (samples is TypedLogicArray<Logic, LogicValue> &&
        samples.dimensions.length != 1) {
      throw ArgumentError('The LLR payload must be a one-dimensional array.');
    }
  }

  @override
  StorageLdpcSoftReadResponse clone({String? name}) =>
      StorageLdpcSoftReadResponse._(
        cloneTypedPayload(logLikelihoodRatios),
        requestIdWidth: requestIdWidth,
        retryLevelWidth: retryLevelWidth,
        name: name ?? this.name,
      );
}

/// Final result of storage-media soft reads and LDPC decoding.
class StorageLdpcDecodeResult extends LogicStructure {
  /// Caller-selected request identifier.
  Logic get requestId => elements[0];

  /// Media block or codeword address.
  Logic get blockAddress => elements[1];

  /// Decoded systematic message.
  Logic get message => elements[2];

  /// Best complete hard-decision codeword.
  Logic get codeword => elements[3];

  /// Syndrome associated with [codeword].
  Logic get syndrome => elements[4];

  /// Retry level used by the final decode attempt.
  Logic get retryLevelUsed => elements[5];

  /// Iterations used by the final decode attempt.
  Logic get iterationsUsed => elements[6];

  /// High when a non-zero retry level was issued.
  Logic get retried => elements[7];

  /// High when the final decoder attempt corrected its input.
  Logic get corrected => elements[8];

  /// High when the final decoder attempt did not converge.
  Logic get uncorrectable => elements[9];

  /// High when every permitted media read ended in a media error.
  Logic get mediaFailure => elements[10];

  /// Width of [requestId].
  final int requestIdWidth;

  /// Width of [blockAddress].
  final int blockAddressWidth;

  /// Width of [message].
  final int messageWidth;

  /// Width of [codeword].
  final int codewordWidth;

  /// Width of [syndrome].
  final int syndromeWidth;

  /// Width of [retryLevelUsed].
  final int retryLevelWidth;

  /// Width of [iterationsUsed].
  final int iterationWidth;

  /// Creates a retained storage decode result.
  StorageLdpcDecodeResult({
    required this.requestIdWidth,
    required this.blockAddressWidth,
    required this.messageWidth,
    required this.codewordWidth,
    required this.syndromeWidth,
    required this.retryLevelWidth,
    required this.iterationWidth,
    String name = 'storage_ldpc_decode_result',
  }) : super(
          [
            Logic(name: 'requestId', width: requestIdWidth),
            Logic(name: 'blockAddress', width: blockAddressWidth),
            Logic(name: 'message', width: messageWidth),
            Logic(name: 'codeword', width: codewordWidth),
            Logic(name: 'syndrome', width: syndromeWidth),
            Logic(name: 'retryLevelUsed', width: retryLevelWidth),
            Logic(name: 'iterationsUsed', width: iterationWidth),
            Logic(name: 'retried'),
            Logic(name: 'corrected'),
            Logic(name: 'uncorrectable'),
            Logic(name: 'mediaFailure'),
          ],
          name: name,
        );

  StorageLdpcDecodeResult._clone(
    LogicStructure original, {
    required this.requestIdWidth,
    required this.blockAddressWidth,
    required this.messageWidth,
    required this.codewordWidth,
    required this.syndromeWidth,
    required this.retryLevelWidth,
    required this.iterationWidth,
    required String name,
  }) : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name,
        );

  @override
  StorageLdpcDecodeResult clone({String? name}) =>
      StorageLdpcDecodeResult._clone(
        this,
        requestIdWidth: requestIdWidth,
        blockAddressWidth: blockAddressWidth,
        messageWidth: messageWidth,
        codewordWidth: codewordWidth,
        syndromeWidth: syndromeWidth,
        retryLevelWidth: retryLevelWidth,
        iterationWidth: iterationWidth,
        name: name ?? this.name,
      );
}

/// Coordinates storage soft-read retries around a replaceable LDPC decoder.
///
/// Each accepted [requests] transaction produces a level-zero [mediaRequests]
/// transaction. A matching [softResponses] transaction supplies a complete
/// replacement LLR vector to [decoderFunctor]. Decoder failure or media error
/// advances the retry level until [maxRetries] is exhausted. The final
/// [results] transaction is retained under backpressure.
/// {@category Error Control}
class StorageLdpcRetryController extends Module {
  /// LDPC code decoded by each attempt.
  final LdpcCode code;

  /// Signed LLR width.
  final int llrWidth;

  /// Number of additional media reads after level zero.
  final int maxRetries;

  /// Width of a request identifier.
  final int requestIdWidth;

  /// Width of a storage block address.
  final int blockAddressWidth;

  /// Width of retry-level fields.
  final int retryLevelWidth;

  /// Width of decoder iteration-count fields.
  final int iterationWidth;

  /// Decoder implementation used for each complete soft-read vector.
  final LdpcDecoderFunctor decoderFunctor;

  /// Incoming block-decode requests.
  late final ReadyValidInterface<StorageLdpcDecodeRequest> requests;

  /// Outgoing media soft-read commands.
  late final ReadyValidInterface<StorageLdpcReadRequest> mediaRequests;

  /// Incoming complete soft-read vectors.
  late final ReadyValidInterface<StorageLdpcSoftReadResponse> softResponses;

  /// Retained final decode results.
  late final ReadyValidInterface<StorageLdpcDecodeResult> results;

  /// High whenever a request is in progress or a result is retained.
  Logic get busy => output('busy');

  /// One-cycle pulse when a non-zero retry level is issued.
  Logic get retryIssued => output('retryIssued');

  /// One-cycle pulse when an unexpected response identifier or level arrives.
  Logic get protocolError => output('protocolError');

  /// Creates a storage LDPC read-retry controller.
  StorageLdpcRetryController({
    required Logic clk,
    required Logic reset,
    required this.code,
    required this.llrWidth,
    required this.maxRetries,
    required this.requestIdWidth,
    required this.blockAddressWidth,
    required this.decoderFunctor,
    required ReadyValidInterface<StorageLdpcDecodeRequest> requests,
    required ReadyValidInterface<StorageLdpcReadRequest> mediaRequests,
    required ReadyValidInterface<StorageLdpcSoftReadResponse> softResponses,
    required ReadyValidInterface<StorageLdpcDecodeResult> results,
    super.name = 'storage_ldpc_retry_controller',
  })  : retryLevelWidth = max(1, (maxRetries + 1).log2Ceil),
        iterationWidth = max(
          1,
          (decoderFunctor.contract.maximumIterations + 1).log2Ceil,
        ),
        super(
          definitionName: schemaQualifiedDefinitionName(
            'StorageLdpcRetryController_'
            'N${code.length}_K${code.messageBits}_Q${llrWidth}_'
            'R${maxRetries}_ID${requestIdWidth}_A${blockAddressWidth}_'
            '${decoderFunctor.identity}_${code.configurationSignature}_',
            [softResponses.data],
          ),
        ) {
    if (maxRetries < 0) {
      throw ArgumentError.value(
          maxRetries, 'maxRetries', 'Must be non-negative.');
    }
    if (requestIdWidth < 1 || blockAddressWidth < 1) {
      throw ArgumentError(
        'Request identifier and block address widths must be positive.',
      );
    }
    _validateInterfaces(requests, mediaRequests, softResponses, results);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.requests = addPairInterfacePorts(
      requests,
      PairRole.consumer,
      uniquify: (original) => 'request_$original',
    );
    this.mediaRequests = addPairInterfacePorts(
      mediaRequests,
      PairRole.provider,
      uniquify: (original) => 'media_request_$original',
    );
    this.softResponses = addPairInterfacePorts(
      softResponses,
      PairRole.consumer,
      uniquify: (original) => 'soft_response_$original',
    );
    this.results = addPairInterfacePorts(
      results,
      PairRole.provider,
      uniquify: (original) => 'result_$original',
    );
    final busyOutput = addOutput('busy');
    final retryIssuedOutput = addOutput('retryIssued');
    final protocolErrorOutput = addOutput('protocolError');

    const idle = 0;
    const issueRead = 1;
    const waitForSoftRead = 2;
    const submitDecode = 3;
    const waitForDecode = 4;
    const retainResult = 5;
    const stateWidth = 3;
    final state = Logic(name: '${name}_state', width: stateWidth);
    final requestId = Logic(name: '${name}_request_id', width: requestIdWidth);
    final blockAddress =
        Logic(name: '${name}_block_address', width: blockAddressWidth);
    final retryLevel =
        Logic(name: '${name}_retry_level', width: retryLevelWidth);
    final softLlrs = cloneTypedPayload(
      this.softResponses.data.logLikelihoodRatios,
      name: '${name}_soft_llrs',
    );
    final retryPulse = Logic(name: '${name}_retry_pulse');
    final protocolErrorPulse = Logic(name: '${name}_protocol_error_pulse');

    final resultMessage =
        Logic(name: '${name}_result_message', width: code.messageBits);
    final resultCodeword =
        Logic(name: '${name}_result_codeword', width: code.length);
    final resultSyndrome =
        Logic(name: '${name}_result_syndrome', width: code.parityBits);
    final resultIterations = Logic(
      name: '${name}_result_iterations',
      width: iterationWidth,
    );
    final resultCorrected = Logic(name: '${name}_result_corrected');
    final resultUncorrectable = Logic(name: '${name}_result_uncorrectable');
    final resultMediaFailure = Logic(name: '${name}_result_media_failure');

    final decoderInput = ReadyValidCodecInterface(
      decoderFunctor.supportsTypedPayloads
          ? cloneTypedPayload(softLlrs, name: '${name}_decoder_llrs')
          : Logic(width: code.length * llrWidth, name: '${name}_decoder_llrs'),
    );
    final decoderOutput = ReadyValidCodecInterface(
      Logic(width: code.messageBits, name: '${name}_decoder_message'),
    );
    final decoder = decoderFunctor(
      clk: localClk,
      reset: localReset,
      code: code,
      llrWidth: llrWidth,
      upstream: decoderInput,
      downstream: decoderOutput,
      name: '${name}_decoder',
    );
    final idleState = state.eq(idle);
    final issueReadState = state.eq(issueRead);
    final waitForSoftReadState = state.eq(waitForSoftRead);
    final submitDecodeState = state.eq(submitDecode);
    final waitForDecodeState = state.eq(waitForDecode);
    final retainResultState = state.eq(retainResult);
    final responseMatches = this.softResponses.data.requestId.eq(requestId) &
        this.softResponses.data.retryLevel.eq(retryLevel);
    final canRetry = retryLevel.lt(maxRetries);
    final mediaRequestAccepted = this.mediaRequests.accepted;
    final softResponseAccepted = this.softResponses.accepted;
    final decoderInputAccepted = decoderInput.accepted;
    final decoderOutputAccepted = decoderOutput.accepted;
    final resultAccepted = this.results.accepted;

    this.requests.ready <= idleState;
    this.mediaRequests.valid <= issueReadState;
    this.mediaRequests.data.requestId <= requestId;
    this.mediaRequests.data.blockAddress <= blockAddress;
    this.mediaRequests.data.retryLevel <= retryLevel;
    this.softResponses.ready <= waitForSoftReadState;
    decoderInput.valid <= submitDecodeState;
    connectPackedPayload(decoderInput.data.data, softLlrs.packed);
    decoderInput.data.start <= Const(1);
    decoderInput.data.last <= Const(1);
    decoderOutput.ready <= waitForDecodeState;
    this.results.valid <= retainResultState;
    this.results.data.requestId <= requestId;
    this.results.data.blockAddress <= blockAddress;
    this.results.data.message <= resultMessage;
    this.results.data.codeword <= resultCodeword;
    this.results.data.syndrome <= resultSyndrome;
    this.results.data.retryLevelUsed <= retryLevel;
    this.results.data.iterationsUsed <= resultIterations;
    this.results.data.retried <= retryLevel.neq(0);
    this.results.data.corrected <= resultCorrected;
    this.results.data.uncorrectable <= resultUncorrectable;
    this.results.data.mediaFailure <= resultMediaFailure;
    busyOutput <= ~idleState;
    retryIssuedOutput <= retryPulse;
    protocolErrorOutput <= protocolErrorPulse;

    Sequential(localClk, reset: localReset, resetValues: {
      state: idle,
      requestId: 0,
      blockAddress: 0,
      retryLevel: 0,
      softLlrs: 0,
      retryPulse: 0,
      protocolErrorPulse: 0,
      resultMessage: 0,
      resultCodeword: 0,
      resultSyndrome: 0,
      resultIterations: 0,
      resultCorrected: 0,
      resultUncorrectable: 0,
      resultMediaFailure: 0,
    }, [
      retryPulse < 0,
      protocolErrorPulse < 0,
      If(this.requests.accepted, then: [
        requestId < this.requests.data.requestId,
        blockAddress < this.requests.data.blockAddress,
        retryLevel < 0,
        state < issueRead,
      ]),
      If(mediaRequestAccepted, then: [
        state < waitForSoftRead,
      ]),
      If(softResponseAccepted, then: [
        If(responseMatches, then: [
          If(this.softResponses.data.mediaError, then: [
            If(canRetry, then: [
              retryLevel < retryLevel + 1,
              retryPulse < 1,
              state < issueRead,
            ], orElse: [
              resultMessage < 0,
              resultCodeword < 0,
              resultSyndrome < 0,
              resultIterations < 0,
              resultCorrected < 0,
              resultUncorrectable < 1,
              resultMediaFailure < 1,
              state < retainResult,
            ]),
          ], orElse: [
            softLlrs < this.softResponses.data.logLikelihoodRatios,
            state < submitDecode,
          ]),
        ], orElse: [
          protocolErrorPulse < 1,
        ]),
      ]),
      If(decoderInputAccepted, then: [
        state < waitForDecode,
      ]),
      If(decoderOutputAccepted, then: [
        If(decoder.status.uncorrectable & canRetry, then: [
          retryLevel < retryLevel + 1,
          retryPulse < 1,
          state < issueRead,
        ], orElse: [
          resultMessage < decoderOutput.data.data,
          resultCodeword < decoder.decodedCodeword,
          resultSyndrome < decoder.syndrome,
          resultIterations < decoder.status.iterationCount,
          resultCorrected < decoder.status.corrected,
          resultUncorrectable < decoder.status.uncorrectable,
          resultMediaFailure < 0,
          state < retainResult,
        ]),
      ]),
      If(resultAccepted, then: [
        state < idle,
      ]),
    ]);
  }

  void _validateInterfaces(
    ReadyValidInterface<StorageLdpcDecodeRequest> requests,
    ReadyValidInterface<StorageLdpcReadRequest> mediaRequests,
    ReadyValidInterface<StorageLdpcSoftReadResponse> softResponses,
    ReadyValidInterface<StorageLdpcDecodeResult> results,
  ) {
    if (requests.data.requestIdWidth != requestIdWidth ||
        requests.data.blockAddressWidth != blockAddressWidth) {
      throw ArgumentError('Decode-request dimensions do not match.');
    }
    if (mediaRequests.data.requestIdWidth != requestIdWidth ||
        mediaRequests.data.blockAddressWidth != blockAddressWidth ||
        mediaRequests.data.retryLevelWidth != retryLevelWidth) {
      throw ArgumentError('Media-request dimensions do not match.');
    }
    final llrs = softResponses.data.llrs;
    if (softResponses.data.requestIdWidth != requestIdWidth ||
        softResponses.data.retryLevelWidth != retryLevelWidth ||
        softResponses.data.llrVectorWidth != code.length * llrWidth ||
        (llrs != null &&
            (llrs.dimensions.single != code.length ||
                llrs.elementWidth != llrWidth))) {
      throw ArgumentError('Soft-response dimensions do not match.');
    }
    if (results.data.requestIdWidth != requestIdWidth ||
        results.data.blockAddressWidth != blockAddressWidth ||
        results.data.messageWidth != code.messageBits ||
        results.data.codewordWidth != code.length ||
        results.data.syndromeWidth != code.parityBits ||
        results.data.retryLevelWidth != retryLevelWidth ||
        results.data.iterationWidth != iterationWidth) {
      throw ArgumentError('Decode-result dimensions do not match.');
    }
  }
}
