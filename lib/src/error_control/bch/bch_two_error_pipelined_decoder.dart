// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_two_error_pipelined_decoder.dart
// Implementation of Bch Two Error Pipelined Decoder.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_berlekamp_massey.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_code.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_correction_stage.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_syndrome_calculator.dart';
import 'package:rohd_hcl/src/error_control/protection/codec_engine.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_codec.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A pipelined, backpressured bounded two-error BCH decoder.
///
/// The first three stages register syndrome generation, locator construction,
/// and correction respectively. Additional stages are registered pass-through
/// stages, allowing timing-oriented retiming without changing the algorithmic
/// partition.
class BchTwoErrorPipelinedDecoder<Input extends Logic, Output extends Logic>
    extends CodecEngine<Input, Output> {
  /// Decode status associated with the output beat.
  late final CodecDecodeStatus status;

  /// Number of registered pipeline stages.
  final int pipelineDepth;

  /// Creates a pipelined bounded two-error decoder.
  BchTwoErrorPipelinedDecoder({
    required Logic clk,
    required Logic reset,
    required BchCode code,
    required super.accept,
    required super.inputFrame,
    required super.resultSchema,
    super.consumeResult,
    this.pipelineDepth = 3,
    super.name = 'bch_two_error_pipelined_decoder',
  }) : super(
          definitionName: widthQualifiedDefinitionName(
            'BchTwoErrorPipelinedDecoder_${code.configurationSignature}_'
            'P${pipelineDepth}_',
            [inputFrame, resultSchema],
          ),
        ) {
    if (pipelineDepth < 3) {
      throw ArgumentError.value(
        pipelineDepth,
        'pipelineDepth',
        'Must be at least three.',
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
    final locator = Logic(
      width: code.field.degree * 3,
      name: 'locator',
    );
    final locatorDegree = Logic(width: 3, name: 'locatorDegree');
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
        final locatorStage = BchBerlekampMassey(
          p.get(syndromes),
          code: code,
          correctionCapacity: 2,
        );
        return [
          p.get(locator) < locatorStage.locator,
          p.get(locatorDegree) < locatorStage.locatorDegree,
        ];
      },
      (p) {
        final correctionStage = BchCorrectionStage(
          p.get(codeword),
          p.get(locator),
          p.get(locatorDegree),
          code: code,
          correctionCapacity: 2,
        );
        return [
          p.get(correctedCodeword) < correctionStage.correctedCodeword,
          p.get(message) < correctionStage.message,
          p.get(errorDetected) < p.get(syndromes).or(),
          p.get(corrected) < p.get(syndromes).or() & correctionStage.valid,
          p.get(uncorrectable) <
              p.get(syndromes).or() & correctionStage.uncorrectable,
        ];
      },
    ];
    for (var index = 3; index < pipelineDepth; index++) {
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
        locator,
        locatorDegree,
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

/// A ready/valid shell over [BchTwoErrorPipelinedDecoder].
class ReadyValidBchTwoErrorPipelinedDecoder<Input extends Logic,
        Output extends Logic>
    extends ReadyValidCodecEngineShell<Input, Output,
        BchTwoErrorPipelinedDecoder<Input, Output>> {
  /// Number of registered pipeline stages.
  final int pipelineDepth;

  /// Decode status associated with the output frame.
  late final CodecDecodeStatus status;

  /// Creates a ready/valid bounded two-error BCH decoder.
  ReadyValidBchTwoErrorPipelinedDecoder({
    required super.clk,
    required super.reset,
    required BchCode code,
    required super.upstream,
    required super.downstream,
    this.pipelineDepth = 3,
    super.name = 'ready_valid_bch_two_error_pipelined_decoder',
  }) : super(
          definitionName: widthQualifiedDefinitionName(
            'ReadyValidBchTwoErrorPipelinedDecoder_'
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
              BchTwoErrorPipelinedDecoder<Input, Output>(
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
