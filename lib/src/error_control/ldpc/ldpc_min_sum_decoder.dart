// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ldpc_min_sum_decoder.dart
// Iterative soft-decision LDPC min-sum decoder.
//
// 2026 September 19
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_linear_transform.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_decoder.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_min_sum_check_node.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_codec.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A multi-cycle flooding-schedule LDPC min-sum decoder.
///
/// The input beat carries one signed two's-complement LLR per codeword
/// variable in a one-dimensional array or packed with variable zero first.
/// Positive LLRs favor zero and negative LLRs favor one. One complete flooding
/// iteration executes per clock cycle.
///
/// Check magnitudes may be normalized by
/// `normalizationNumerator / 2^normalizationShift`, then reduced by [offset].
/// The defaults implement plain min-sum. A positive [offset] implements offset
/// min-sum; a fractional normalization implements normalized min-sum.
///
/// A clean hard decision completes with zero iterations. Otherwise decoding
/// stops early when all parity checks pass or after [maxIterations]. The
/// retained output and [status] remain stable under downstream backpressure.
/// Convergence proves only that a codeword was found; LDPC decoding does not
/// provide a bounded-distance correction guarantee.
/// {@category Error Control}
class LdpcMinSumDecoder<Input extends Logic, Output extends Logic>
    extends Module implements LdpcDecoder<Input, Output> {
  /// Code descriptor used by this decoder.
  @override
  final LdpcCode code;

  /// Width of each signed LLR.
  @override
  final int llrWidth;

  /// Maximum flooding iterations per accepted block.
  final int maxIterations;

  /// Numerator of the check-magnitude normalization factor.
  final int normalizationNumerator;

  /// Power-of-two denominator shift of the normalization factor.
  final int normalizationShift;

  /// Non-negative offset subtracted from normalized check magnitudes.
  final int offset;

  @override
  late final LdpcDecoderContract decoderContract = LdpcDecoderContract(
    inputKind: LdpcDecoderInputKind.softDecision,
    schedule: LdpcDecoderScheduleKind.flooding,
    stateStorage: LdpcDecoderStateStorageKind.registers,
    maximumIterations: maxIterations,
    checkParallelism: 0,
    supportsEarlyTermination: true,
    supportsNormalization: true,
    supportsOffset: true,
    supportsInPlaceRefinement: false,
  );

  /// Framed soft-input codeword channel.
  @override
  late final ReadyValidCodecInterface<Input> upstream;

  /// Decoded systematic-message channel.
  @override
  late final ReadyValidCodecInterface<Output> downstream;

  /// Decode status associated with the retained output.
  @override
  late final CodecDecodeStatus status;

  /// Best hard-decision codeword associated with the output.
  @override
  Logic get decodedCodeword => output('decodedCodeword');

  /// Final syndrome associated with the output.
  @override
  Logic get syndrome => output('syndrome');

  /// High while iterative decoding owns an input block.
  @override
  Logic get busy => output('busy');

  /// Creates an iterative soft-decision min-sum decoder.
  LdpcMinSumDecoder({
    required Logic clk,
    required Logic reset,
    required this.code,
    required this.llrWidth,
    required this.maxIterations,
    required ReadyValidCodecInterface<Input> upstream,
    required ReadyValidCodecInterface<Output> downstream,
    this.normalizationNumerator = 1,
    this.normalizationShift = 0,
    this.offset = 0,
    super.name = 'ldpc_min_sum_decoder',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'LdpcMinSumDecoder_N${code.length}_'
            'K${code.messageBits}_Q${llrWidth}_I${maxIterations}_'
            'A${normalizationNumerator}S${normalizationShift}_O${offset}_'
            '${code.configurationSignature}_',
            [upstream.data, downstream.data],
          ),
        ) {
    validateLdpcMinSumConfiguration(
      llrWidth: llrWidth,
      maxIterations: maxIterations,
      normalizationNumerator: normalizationNumerator,
      normalizationShift: normalizationShift,
      offset: offset,
    );
    validateLdpcDecoderPayloads(upstream.data.data, downstream.data.data,
        code: code, llrWidth: llrWidth);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.upstream = addPairInterfacePorts(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    this.downstream = addPairInterfacePorts(
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    addOutput('decodedCodeword', width: code.length);
    addOutput('syndrome', width: code.parityBits);
    addOutput('busy');
    final iterationWidth = _maximum(1, (maxIterations + 1).log2Ceil);
    status = addTypedOutput(
      'status',
      CodecDecodeStatus(iterationWidth: iterationWidth).clone,
    );

    final processing = Logic(name: '${name}_processing');
    final outputValid = Logic(name: '${name}_output_valid');
    final iteration = Logic(name: '${name}_iteration', width: iterationWidth);
    final inputHadError = Logic(name: '${name}_input_had_error');
    final channelLlrs = [
      for (var variable = 0; variable < code.length; variable++)
        Logic(name: '${name}_channel_$variable', width: llrWidth),
    ];
    final variableToCheck = [
      for (var edge = 0; edge < code.edgeCount; edge++)
        Logic(name: '${name}_variable_to_check_$edge', width: llrWidth),
    ];
    final outputMessage =
        Logic(name: '${name}_output_message', width: code.messageBits);
    final outputCodeword =
        Logic(name: '${name}_output_codeword', width: code.length);
    final outputSyndrome =
        Logic(name: '${name}_output_syndrome', width: code.parityBits);
    final outputStart = Logic(name: '${name}_output_start');
    final outputLast = Logic(name: '${name}_output_last');
    final outputErrorDetected = Logic(name: '${name}_output_error_detected');
    final outputCorrected = Logic(name: '${name}_output_corrected');
    final outputUncorrectable = Logic(name: '${name}_output_uncorrectable');
    final outputIterations =
        Logic(name: '${name}_output_iterations', width: iterationWidth);

    final packedInput = this.upstream.data.data.packed;
    final inputLlrs = [
      for (var variable = 0; variable < code.length; variable++)
        packedInput.getRange(variable * llrWidth, (variable + 1) * llrWidth),
    ];
    final inputHardCodeword = _packHardDecisions(inputLlrs);
    final inputSyndrome = BinaryLinearTransform(
      inputHardCodeword,
      matrix: code.parityCheckMatrix,
      name: '${name}_input_syndrome',
    ).result;

    final checkToVariable = List<Logic>.filled(
      code.edgeCount,
      Const(0, width: llrWidth),
    );
    for (var check = 0; check < code.parityBits; check++) {
      final incident = code.checkEdges[check];
      final node = LdpcMinSumCheckNode(
        [
          for (final edgeIndex in incident) variableToCheck[edgeIndex],
        ],
        normalizationNumerator: normalizationNumerator,
        normalizationShift: normalizationShift,
        offset: offset,
        name: '${name}_check_$check',
      );
      for (var localEdge = 0; localEdge < incident.length; localEdge++) {
        final edgeIndex = incident[localEdge];
        checkToVariable[edgeIndex] = node.messages[localEdge];
      }
    }

    final posterior = <Logic>[];
    for (var variable = 0; variable < code.length; variable++) {
      posterior.add(
        saturatingLdpcSignedSum(
          [
            channelLlrs[variable],
            for (final edgeIndex in code.variableEdges[variable])
              checkToVariable[edgeIndex],
          ],
          width: llrWidth,
          name: '${name}_posterior_$variable',
        ),
      );
    }
    final nextVariableToCheck = <Logic>[];
    for (var edgeIndex = 0; edgeIndex < code.edgeCount; edgeIndex++) {
      final variable = code.edges[edgeIndex].variable;
      nextVariableToCheck.add(
        saturatingLdpcSignedSum(
          [
            channelLlrs[variable],
            for (final otherEdge in code.variableEdges[variable])
              if (otherEdge != edgeIndex) checkToVariable[otherEdge],
          ],
          width: llrWidth,
          name: '${name}_next_variable_to_check_$edgeIndex',
        ),
      );
    }
    final nextHardCodeword = _packHardDecisions(posterior);
    final nextSyndrome = BinaryLinearTransform(
      nextHardCodeword,
      matrix: code.parityCheckMatrix,
      name: '${name}_next_syndrome',
    ).result;
    final nextMessage = _extractMessage(nextHardCodeword, code);
    final inputMessage = _extractMessage(inputHardCodeword, code);
    final inputAccepted = this.upstream.accepted;
    final outputAccepted = outputValid & this.downstream.ready;
    final inputClean = ~inputSyndrome.or();
    final nextConverged = ~nextSyndrome.or();
    final nextIteration = iteration + Const(1, width: iterationWidth);
    final finalIteration = nextIteration.eq(maxIterations);

    this.upstream.ready <= ~processing & (~outputValid | this.downstream.ready);
    this.downstream.valid <= outputValid;
    connectPackedPayload(this.downstream.data.data, outputMessage);
    this.downstream.data.start <= outputStart;
    this.downstream.data.last <= outputLast;
    decodedCodeword <= outputCodeword;
    syndrome <= outputSyndrome;
    busy <= processing;
    status.errorDetected <= outputErrorDetected;
    status.corrected <= outputCorrected;
    status.uncorrectable <= outputUncorrectable;
    status.frameDone <= outputValid & outputLast;
    status.iterationCount <= outputIterations;

    Sequential(localClk, reset: localReset, resetValues: {
      processing: 0,
      outputValid: 0,
      iteration: 0,
      inputHadError: 0,
      outputMessage: 0,
      outputCodeword: 0,
      outputSyndrome: 0,
      outputStart: 0,
      outputLast: 0,
      outputErrorDetected: 0,
      outputCorrected: 0,
      outputUncorrectable: 0,
      outputIterations: 0,
      for (final llr in channelLlrs) llr: 0,
      for (final message in variableToCheck) message: 0,
    }, [
      If(outputAccepted, then: [outputValid < 0]),
      If(inputAccepted, then: [
        outputStart < this.upstream.data.start,
        outputLast < this.upstream.data.last,
        inputHadError < ~inputClean,
        If(inputClean, then: [
          processing < 0,
          outputValid < 1,
          outputMessage < inputMessage,
          outputCodeword < inputHardCodeword,
          outputSyndrome < inputSyndrome,
          outputErrorDetected < 0,
          outputCorrected < 0,
          outputUncorrectable < 0,
          outputIterations < 0,
        ], orElse: [
          processing < 1,
          iteration < 0,
          for (var variable = 0; variable < code.length; variable++)
            channelLlrs[variable] < inputLlrs[variable],
          for (var edge = 0; edge < code.edgeCount; edge++)
            variableToCheck[edge] < inputLlrs[code.edges[edge].variable],
        ]),
      ]),
      If(processing, then: [
        for (var edge = 0; edge < code.edgeCount; edge++)
          variableToCheck[edge] < nextVariableToCheck[edge],
        iteration < nextIteration,
        If(nextConverged | finalIteration, then: [
          processing < 0,
          outputValid < 1,
          outputMessage < nextMessage,
          outputCodeword < nextHardCodeword,
          outputSyndrome < nextSyndrome,
          outputErrorDetected < inputHadError,
          outputCorrected < inputHadError & nextConverged,
          outputUncorrectable < ~nextConverged,
          outputIterations < nextIteration,
        ]),
      ]),
    ]);
  }

  static Logic _packHardDecisions(List<Logic> llrs) =>
      [for (final llr in llrs) llr[-1]].rconcat();

  static Logic _extractMessage(Logic codeword, LdpcCode code) =>
      [for (final column in code.messageColumns) codeword[column]].rconcat();
}

int _maximum(int left, int right) => left > right ? left : right;

/// Creates a replaceable flooding min-sum decoder implementation.
LdpcDecoderFunctor floodingMinSumLdpcDecoderFunctor({
  required int maxIterations,
  int normalizationNumerator = 1,
  int normalizationShift = 0,
  int offset = 0,
}) =>
    LdpcDecoderFunctor.typed(
      identity: 'floodingMinSum_I${maxIterations}_'
          'A${normalizationNumerator}S${normalizationShift}_O$offset',
      contract: LdpcDecoderContract(
        inputKind: LdpcDecoderInputKind.softDecision,
        schedule: LdpcDecoderScheduleKind.flooding,
        stateStorage: LdpcDecoderStateStorageKind.registers,
        maximumIterations: maxIterations,
        checkParallelism: 0,
        supportsEarlyTermination: true,
        supportsNormalization: true,
        supportsOffset: true,
        supportsInPlaceRefinement: false,
      ),
      build: <Input extends Logic, Output extends Logic>({
        required clk,
        required reset,
        required code,
        required llrWidth,
        required upstream,
        required downstream,
        required name,
      }) =>
          LdpcMinSumDecoder<Input, Output>(
        clk: clk,
        reset: reset,
        code: code,
        llrWidth: llrWidth,
        maxIterations: maxIterations,
        upstream: upstream,
        downstream: downstream,
        normalizationNumerator: normalizationNumerator,
        normalizationShift: normalizationShift,
        offset: offset,
        name: name,
      ),
    );
