// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_general_pipelined_decoder.dart
// Implementation of Bch General Pipelined Decoder.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_berlekamp_massey.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_code.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_correction_stage.dart';
import 'package:rohd_hcl/src/error_control/bch/bch_syndrome_calculator.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_codec.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A capacity-parameterized pipelined BCH decoder.
///
/// The first three stages register syndrome generation, locator construction,
/// and correction. Additional stages are registered pass-through stages.
class BchGeneralPipelinedDecoder<Input extends Logic, Output extends Logic>
    extends Module {
  /// Input codeword channel.
  late final ReadyValidCodecInterface<Input> upstream;

  /// Output message channel.
  late final ReadyValidCodecInterface<Output> downstream;

  /// Decode status associated with the output beat.
  late final CodecDecodeStatus status;

  /// Number of registered pipeline stages.
  final int pipelineDepth;

  /// Creates a capacity-parameterized pipelined decoder.
  BchGeneralPipelinedDecoder({
    required Logic clk,
    required Logic reset,
    required BchCode code,
    required int correctionCapacity,
    required ReadyValidCodecInterface<Input> upstream,
    required ReadyValidCodecInterface<Output> downstream,
    this.pipelineDepth = 3,
    super.name = 'bch_general_pipelined_decoder',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'BchGeneralPipelinedDecoder_${code.configurationSignature}_'
            'T${correctionCapacity}_P${pipelineDepth}_',
            [upstream.data, downstream.data],
          ),
        ) {
    if (correctionCapacity < 1) {
      throw ArgumentError.value(correctionCapacity, 'correctionCapacity');
    }
    if (pipelineDepth < 3) {
      throw ArgumentError.value(
        pipelineDepth,
        'pipelineDepth',
        'Must be at least three.',
      );
    }
    if (code.designedDistance - 1 < correctionCapacity * 2) {
      throw ArgumentError(
        'BCH designed distance must provide twice the correction capacity '
        'in consecutive syndromes.',
      );
    }
    if (upstream.data.data.width != code.length) {
      throw PortWidthMismatchException(upstream.data.data, code.length);
    }
    if (downstream.data.data.width != code.messageBits) {
      throw PortWidthMismatchException(
        downstream.data.data,
        code.messageBits,
      );
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');

    final codeword = this.upstream.data.data.packed;
    final syndromeCalculator = BchSyndromeCalculator(codeword, code: code);
    final syndromes = syndromeCalculator.syndromes;
    final locator = Logic(
      width: code.field.degree * (correctionCapacity + 1),
      name: 'locator',
    );
    final locatorDegree =
        Logic(width: (correctionCapacity + 1).bitLength, name: 'locatorDegree');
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
          correctionCapacity: correctionCapacity,
        );
        return [
          p.get(locator) < locatorStage.locator,
          // The bounded two-error locator exposes an extra degree bit.
          p.get(locatorDegree) <
              locatorStage.locatorDegree.getRange(0, locatorDegree.width),
        ];
      },
      (p) {
        final correctionStage = BchCorrectionStage(
          p.get(codeword),
          p.get(locator),
          p.get(locatorDegree),
          code: code,
          correctionCapacity: correctionCapacity,
        );
        final detected = p.get(syndromes).or();
        return [
          p.get(correctedCodeword) < correctionStage.correctedCodeword,
          p.get(message) < correctionStage.message,
          p.get(errorDetected) < detected,
          p.get(corrected) < detected & correctionStage.valid,
          p.get(uncorrectable) < detected & correctionStage.uncorrectable,
        ];
      },
    ];
    for (var index = 3; index < pipelineDepth; index++) {
      stageOperations.add((p) => []);
    }

    final pipeline = ReadyValidPipeline(
      localClk,
      this.upstream.valid,
      this.downstream.ready,
      reset: localReset,
      signals: [
        codeword,
        syndromes,
        this.upstream.data.start,
        this.upstream.data.last,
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

    this.upstream.ready <= pipeline.readyPipeIn;
    this.downstream.valid <= pipeline.validPipeOut;
    connectPackedPayload(this.downstream.data.data, pipeline.get(message));
    this.downstream.data.start <= pipeline.get(this.upstream.data.start);
    this.downstream.data.last <= pipeline.get(this.upstream.data.last);

    status = addTypedOutput(
      'status',
      CodecDecodeStatus(iterationWidth: pipelineDepth.bitLength).clone,
    );
    status.errorDetected <= pipeline.get(errorDetected);
    status.corrected <= pipeline.get(corrected);
    status.uncorrectable <= pipeline.get(uncorrectable);
    status.frameDone <= pipeline.get(this.upstream.data.last);
    status.iterationCount <=
        Const(pipelineDepth, width: status.iterationCount.width);
  }
}
