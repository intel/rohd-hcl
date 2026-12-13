// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_single_error_pipelined_decoder.dart
// Implementation of Bch Pipelined Decoder.
//
// 2026 September 5
// Updated: 2026 December 13
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_code.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_syndrome_calculator.dart';
import 'package:rohd_hcl/src/error_control/protection/codec_engine.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_codec.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A configurable-depth, backpressured BCH single-error decoder.
///
/// Stage one registers the received codeword and its packed syndromes.
/// Stage two performs the single-error match and correction. The implementation
/// uses ROHD's [ReadyValidPipeline] so bubbles, stalls, and frame metadata are
/// handled by the reusable pipeline protocol rather than decoder-specific
/// registers. Additional stages are registered pass-through stages.
class BchSingleErrorPipelinedDecoder<Input extends Logic, Output extends Logic>
    extends CodecEngine<Input, Output> {
  /// Decode status associated with the output beat.
  late final CodecDecodeStatus status;

  /// Number of registered stages in the decoder.
  final int pipelineDepth;

  /// Creates a pipelined decoder.
  BchSingleErrorPipelinedDecoder({
    required Logic clk,
    required Logic reset,
    required BchCode code,
    required super.accept,
    required super.inputFrame,
    required super.resultSchema,
    super.consumeResult,
    this.pipelineDepth = 2,
    super.name = 'bch_single_error_pipelined_decoder',
  }) : super(
          definitionName: widthQualifiedDefinitionName(
            'BchSingleErrorPipelinedDecoder_${code.configurationSignature}_'
            'P${pipelineDepth}_',
            [inputFrame, resultSchema],
          ),
        ) {
    if (pipelineDepth < 2) {
      throw ArgumentError.value(
        pipelineDepth,
        'pipelineDepth',
        'Must be at least two.',
      );
    }
    if (inputFrame.data.width != code.length) {
      throw PortWidthMismatchException(inputFrame.data, code.length);
    }
    if (result.data.width != code.messageBits) {
      throw PortWidthMismatchException(
        result.data,
        code.messageBits,
      );
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final codeword = inputFrame.data.packed;
    final syndromeCalculator = BchSyndromeCalculator(codeword, code: code);
    final syndromes = syndromeCalculator.syndromes;
    final correctedCodeword =
        Logic(width: code.length, name: 'correctedCodeword');
    final message = Logic(width: code.messageBits, name: 'message');
    final errorDetected = Logic(name: 'errorDetected');
    final corrected = Logic(name: 'corrected');
    final uncorrectable = Logic(name: 'uncorrectable');

    final stageOperations = <List<Conditional> Function(PipelineStageInfo)>[
      (p) => [
            p.get(syndromes) < syndromeCalculator.syndromes,
          ],
      (p) {
        final syndromeNonzero = p.get(syndromes).or();
        Logic correctionMask = Const(0, width: code.length);
        Logic matched = Const(0);
        for (var position = 0; position < code.length; position++) {
          Logic positionMatch = Const(1);
          for (var index = 0;
              index < syndromeCalculator.syndromeCount;
              index++) {
            final syndrome = p.get(syndromes).slice(
                  (index + 1) * syndromeCalculator.syndromeWidth - 1,
                  index * syndromeCalculator.syndromeWidth,
                );
            final expected = code.field.x.pow(
              BigInt.from(
                  ((code.firstRoot + index) * position) % code.fullLength),
            );
            positionMatch = positionMatch &
                syndrome.eq(Const(expected.logicValue, preferredRadix: 2));
          }
          matched = matched | positionMatch;
          correctionMask = correctionMask |
              mux(
                positionMatch,
                Logic.from(Const(BigInt.one << position, width: code.length)),
                Logic.from(Const(0, width: code.length)),
              );
        }
        final correctedValue = p.get(codeword) ^ correctionMask;
        return [
          p.get(correctedCodeword) < correctedValue,
          p.get(message) <
              correctedValue.slice(code.length - 1, code.parityBits),
          p.get(errorDetected) < syndromeNonzero,
          p.get(corrected) < matched & syndromeNonzero,
          p.get(uncorrectable) < syndromeNonzero & ~matched,
        ];
      },
    ];
    for (var index = 2; index < pipelineDepth; index++) {
      stageOperations.add((p) => []);
    }

    final pipeline = ReadyValidPipeline(
      localClk,
      accept,
      resultReady,
      reset: localReset,
      signals: [
        codeword,
        syndromes,
        inputFrame.start,
        inputFrame.last,
        correctedCodeword,
        message,
        errorDetected,
        corrected,
        uncorrectable,
      ],
      stages: stageOperations,
    );

    canAccept <= pipeline.readyPipeIn;
    resultValid <= pipeline.validPipeOut;
    connectPackedPayload(result.data, pipeline.get(message));
    result.start <= pipeline.get(inputFrame.start);
    result.last <= pipeline.get(inputFrame.last);

    status = addTypedOutput(
      'status',
      CodecDecodeStatus(iterationWidth: pipelineDepth.bitLength).clone,
    );
    status.errorDetected <= pipeline.get(errorDetected);
    status.corrected <= pipeline.get(corrected);
    status.uncorrectable <= pipeline.get(uncorrectable);
    status.frameDone <= pipeline.get(inputFrame.last);
    status.iterationCount <=
        Const(pipelineDepth, width: status.iterationCount.width);
  }
}

/// A ready/valid shell over [BchSingleErrorPipelinedDecoder].
class ReadyValidBchSingleErrorPipelinedDecoder<Input extends Logic,
        Output extends Logic>
    extends ReadyValidCodecEngineShell<Input, Output,
        BchSingleErrorPipelinedDecoder<Input, Output>> {
  /// Number of registered pipeline stages.
  final int pipelineDepth;

  /// Decode status associated with the output frame.
  late final CodecDecodeStatus status;

  /// Creates a ready/valid pipelined single-error BCH decoder.
  ReadyValidBchSingleErrorPipelinedDecoder({
    required super.clk,
    required super.reset,
    required BchCode code,
    required super.upstream,
    required super.downstream,
    this.pipelineDepth = 2,
    super.name = 'ready_valid_bch_single_error_pipelined_decoder',
  }) : super(
          definitionName: widthQualifiedDefinitionName(
            'ReadyValidBchSingleErrorPipelinedDecoder_'
            '${code.configurationSignature}_'
            'P${pipelineDepth}_',
            [upstream.data, downstream.data],
          ),
          buildEngine: ({
            required clk,
            required reset,
            required accept,
            required inputFrame,
            required resultSchema,
            required consumeResult,
            required name,
          }) =>
              BchSingleErrorPipelinedDecoder<Input, Output>(
            clk: clk,
            reset: reset,
            code: code,
            accept: accept,
            inputFrame: inputFrame,
            resultSchema: resultSchema,
            consumeResult: consumeResult,
            pipelineDepth: pipelineDepth,
            name: name,
          ),
        ) {
    status = addTypedOutput('status', engine.status.clone)..gets(engine.status);
  }
}
