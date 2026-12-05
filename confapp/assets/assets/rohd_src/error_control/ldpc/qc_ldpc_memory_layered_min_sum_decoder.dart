// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// qc_ldpc_memory_layered_min_sum_decoder.dart
// Memory-backed partially parallel layered QC-LDPC min-sum decoder.
//
// 2026 September 19
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_linear_transform.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_decoder.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_min_sum_check_node.dart';
import 'package:rohd_hcl/src/error_control/ldpc/qc_ldpc_decoder_state.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/adapters/ready_valid_codec.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Builds a synchronous-memory-backed layered QC-LDPC decoder functor.
LdpcDecoderCoreFunctor memoryLayeredMinSumLdpcDecoderCoreFunctor({
  required int parallelism,
  required int maxIterations,
  int normalizationNumerator = 1,
  int normalizationShift = 0,
  int offset = 0,
  QcLdpcDecoderStateFunctor stateFunctor = registerQcLdpcDecoderStateFunctor,
}) =>
    LdpcDecoderCoreFunctor(
      identity: 'memoryLayeredMinSumP${parallelism}I${maxIterations}_'
          'A${normalizationNumerator}S${normalizationShift}O${offset}_'
          '${stateFunctor.identity}',
      contract: LdpcDecoderContract.minSum(
        schedule: LdpcDecoderScheduleKind.layered,
        stateStorage: LdpcDecoderStateStorageKind.synchronousMemory,
        maximumIterations: maxIterations,
        checkParallelism: parallelism,
      ),
      build: <Input extends Logic, Output extends Logic>({
        required clk,
        required reset,
        required code,
        required llrWidth,
        required accept,
        required inputFrame,
        required resultSchema,
        required consumeResult,
        required name,
      }) {
        if (code is! QcLdpcCode) {
          throw ArgumentError.value(
            code,
            'code',
            'The memory-backed layered implementation requires QcLdpcCode.',
          );
        }
        return QcLdpcMemoryLayeredMinSumDecoderCore<Input, Output>(
          clk: clk,
          reset: reset,
          code: code,
          schedule: QcLdpcLayerSchedule(code: code, parallelism: parallelism),
          llrWidth: llrWidth,
          maxIterations: maxIterations,
          accept: accept,
          inputFrame: inputFrame,
          resultSchema: resultSchema,
          consumeResult: consumeResult,
          normalizationNumerator: normalizationNumerator,
          normalizationShift: normalizationShift,
          offset: offset,
          stateFunctor: stateFunctor,
          name: name,
        );
      },
    );

/// Builds the ready/valid shell recipe for the memory-backed layered engine.
LdpcDecoderFunctor memoryLayeredMinSumLdpcDecoderFunctor({
  required int parallelism,
  required int maxIterations,
  int normalizationNumerator = 1,
  int normalizationShift = 0,
  int offset = 0,
  QcLdpcDecoderStateFunctor stateFunctor = registerQcLdpcDecoderStateFunctor,
}) =>
    LdpcDecoderFunctor.typed(
      identity: 'memoryLayeredMinSumP${parallelism}I${maxIterations}_'
          'A${normalizationNumerator}S${normalizationShift}O${offset}_'
          '${stateFunctor.identity}',
      contract: LdpcDecoderContract.minSum(
        schedule: LdpcDecoderScheduleKind.layered,
        stateStorage: LdpcDecoderStateStorageKind.synchronousMemory,
        maximumIterations: maxIterations,
        checkParallelism: parallelism,
      ),
      build: <Input extends Logic, Output extends Logic>({
        required clk,
        required reset,
        required code,
        required llrWidth,
        required upstream,
        required downstream,
        required name,
      }) {
        if (code is! QcLdpcCode) {
          throw ArgumentError.value(
            code,
            'code',
            'The memory-backed layered implementation requires QcLdpcCode.',
          );
        }
        return QcLdpcMemoryLayeredMinSumDecoder<Input, Output>(
          clk: clk,
          reset: reset,
          code: code,
          schedule: QcLdpcLayerSchedule(
            code: code,
            parallelism: parallelism,
          ),
          llrWidth: llrWidth,
          maxIterations: maxIterations,
          upstream: upstream,
          downstream: downstream,
          normalizationNumerator: normalizationNumerator,
          normalizationShift: normalizationShift,
          offset: offset,
          stateFunctor: stateFunctor,
          name: name,
        );
      },
    );

/// A partially parallel layered QC-LDPC decoder with banked state storage.
///
/// Channel beliefs and check-to-variable messages are initialized
/// sequentially, then accessed through [QcLdpcDecoderState]. Each schedule
/// step performs a one-cycle state read followed by a check-node calculation
/// and writeback. The hard-decision shadow register permits a syndrome test
/// after every complete layer sweep without adding state-memory read ports.
/// {@category Error Control}
class QcLdpcMemoryLayeredMinSumDecoderCore<In extends Logic, Out extends Logic>
    extends LdpcDecoderCore<In, Out> {
  /// Quasi-cyclic code descriptor.
  @override
  final QcLdpcCode code;

  /// Conflict-free partially parallel layer schedule.
  final QcLdpcLayerSchedule schedule;

  /// Width of each signed two's-complement LLR.
  @override
  final int llrWidth;

  /// Maximum complete layer sweeps.
  final int maxIterations;

  /// Numerator of the check-magnitude normalization factor.
  final int normalizationNumerator;

  /// Power-of-two denominator shift of the normalization factor.
  final int normalizationShift;

  /// Non-negative offset subtracted from normalized check magnitudes.
  final int offset;

  /// State-storage implementation used by the decoder.
  final QcLdpcDecoderStateFunctor stateFunctor;

  @override
  late final LdpcDecoderContract decoderContract = LdpcDecoderContract.minSum(
    schedule: LdpcDecoderScheduleKind.layered,
    stateStorage: LdpcDecoderStateStorageKind.synchronousMemory,
    maximumIterations: maxIterations,
    checkParallelism: schedule.parallelism,
  );

  /// Decode status associated with the retained output.
  @override
  late final CodecDecodeStatus status;

  /// Best hard-decision codeword associated with the output.
  @override
  Logic get decodedCodeword => output('decodedCodeword');

  /// Final syndrome associated with the output.
  @override
  Logic get syndrome => output('syndrome');

  /// High while a block is being initialized or decoded.
  @override
  Logic get busy => output('busy');

  /// Current zero-based schedule-step index.
  Logic get scheduleStep => output('scheduleStep');

  /// Number of complete iterations preceding the current step.
  Logic get currentIteration => output('currentIteration');

  /// Indicates an illegal simultaneous initialization and update collision.
  Logic get stateWriteConflict => output('stateWriteConflict');

  /// Creates a memory-backed partially parallel layered decoder.
  QcLdpcMemoryLayeredMinSumDecoderCore({
    required Logic clk,
    required Logic reset,
    required this.code,
    required this.schedule,
    required this.llrWidth,
    required this.maxIterations,
    required super.accept,
    required super.inputFrame,
    required super.resultSchema,
    super.consumeResult,
    this.normalizationNumerator = 1,
    this.normalizationShift = 0,
    this.offset = 0,
    this.stateFunctor = registerQcLdpcDecoderStateFunctor,
    super.name = 'qc_ldpc_memory_layered_min_sum_decoder',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'QcLdpcMemoryLayeredMinSumDecoderCore_'
            'N${code.length}_K${code.messageBits}_Z${code.liftingSize}_'
            'P${schedule.parallelism}_Q${llrWidth}_I${maxIterations}_'
            'A${normalizationNumerator}S${normalizationShift}_O${offset}_'
            'M${stateFunctor.identity}_${code.configurationSignature}_',
            [inputFrame, resultSchema],
          ),
        ) {
    if (!identical(schedule.code, code)) {
      throw ArgumentError(
        'The QC schedule must have been constructed from this code object.',
      );
    }
    if (code.checkDegrees.any((degree) => degree < 2)) {
      throw ArgumentError('Every scheduled parity check must have degree 2+.');
    }
    validateLdpcMinSumConfiguration(
      llrWidth: llrWidth,
      maxIterations: maxIterations,
      normalizationNumerator: normalizationNumerator,
      normalizationShift: normalizationShift,
      offset: offset,
    );
    validateLdpcDecoderPayloads(inputFrame.data, result.data,
        code: code, llrWidth: llrWidth);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    const idleState = 0;
    const initializeState = 1;
    const issueReadState = 2;
    const awaitReadState = 3;
    const stateWidth = 2;
    final stepWidth = max(1, schedule.stepCount.log2Ceil);
    final iterationWidth = max(1, (maxIterations + 1).log2Ceil);
    final initializationCycles = max(code.length, code.edgeCount);
    final initializationWidth = max(1, initializationCycles.log2Ceil);
    final variableWidth = max(1, code.length.log2Ceil);
    final edgeWidth = max(1, code.edgeCount.log2Ceil);
    final maximumDegree = code.checkDegrees.reduce(max);
    final slotCount = schedule.parallelism * maximumDegree;
    final packedStateWidth = slotCount * llrWidth;

    addOutput('decodedCodeword', width: code.length);
    addOutput('syndrome', width: code.parityBits);
    addOutput('busy');
    addOutput('scheduleStep', width: stepWidth);
    addOutput('currentIteration', width: iterationWidth);
    addOutput('stateWriteConflict');
    status = addTypedOutput(
      'status',
      CodecDecodeStatus(iterationWidth: iterationWidth).clone,
    );

    final state = Logic(name: '${name}_state', width: stateWidth);
    final outputValid = Logic(name: '${name}_output_valid');
    final step = Logic(name: '${name}_step', width: stepWidth);
    final iteration = Logic(name: '${name}_iteration', width: iterationWidth);
    final initializationIndex = Logic(
      name: '${name}_initialization_index',
      width: initializationWidth,
    );
    final retainedLlrs =
        cloneTypedPayload(inputFrame.data, name: '${name}_retained_llrs');
    final hardCodeword =
        Logic(name: '${name}_hard_codeword', width: code.length);
    final inputHadError = Logic(name: '${name}_input_had_error');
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

    final packedInput = inputFrame.data.packed;
    final packedRetained = retainedLlrs.packed;
    final inputLlrs = [
      for (var variable = 0; variable < code.length; variable++)
        packedInput.getRange(variable * llrWidth, (variable + 1) * llrWidth),
    ];
    final retainedLlrValues = [
      for (var variable = 0; variable < code.length; variable++)
        packedRetained.getRange(variable * llrWidth, (variable + 1) * llrWidth),
    ];
    final inputHardCodeword = _packHardDecisions(inputLlrs);
    final inputSyndrome = BinaryLinearTransform(
      inputHardCodeword,
      matrix: code.parityCheckMatrix,
      name: '${name}_input_syndrome',
    ).result;
    final inputClean = ~inputSyndrome.or();

    final readEnable = state.eq(issueReadState);
    final updateEnable = Logic(name: '${name}_update_enable');
    final initializeEnable = state.eq(initializeState);
    final beliefInitializeEnable =
        initializeEnable & initializationIndex.lt(code.length);
    final messageInitializeEnable =
        initializeEnable & initializationIndex.lt(code.edgeCount);
    final beliefInitializeVariable =
        initializationIndex.getRange(0, variableWidth);
    final messageInitializeEdge = initializationIndex.getRange(0, edgeWidth);
    final beliefInitializeData =
        retainedLlrValues.selectIndex(beliefInitializeVariable);
    final beliefUpdateInput =
        Logic(name: '${name}_belief_update', width: packedStateWidth);
    final messageUpdateInput =
        Logic(name: '${name}_message_update', width: packedStateWidth);
    final stateStorage = stateFunctor(
      clk: localClk,
      reset: localReset,
      schedule: schedule,
      llrWidth: llrWidth,
      readEnable: readEnable,
      readStep: step,
      updateEnable: updateEnable,
      updateStep: step,
      updateBeliefs: beliefUpdateInput,
      updateMessages: messageUpdateInput,
      beliefInitializeEnable: beliefInitializeEnable,
      beliefInitializeVariable: beliefInitializeVariable,
      beliefInitializeData: beliefInitializeData,
      messageInitializeEnable: messageInitializeEnable,
      messageInitializeEdge: messageInitializeEdge,
      messageInitializeData: Const(0, width: llrWidth),
      name: '${name}_state_storage',
    );
    updateEnable <= state.eq(awaitReadState) & stateStorage.readValid;

    final updatedMessages = <Logic>[];
    final updatedBeliefs = <Logic>[];
    for (var lane = 0; lane < schedule.parallelism; lane++) {
      final laneStart = lane * maximumDegree;
      final activeMask = stateStorage.readActiveMask.slice(
        laneStart + maximumDegree - 1,
        laneStart,
      );
      final extrinsic = [
        for (var slot = 0; slot < maximumDegree; slot++)
          saturatingLdpcSignedDifference(
            stateStorage.readBeliefs[laneStart + slot],
            stateStorage.readMessages[laneStart + slot],
            width: llrWidth,
            name: '${name}_lane_${lane}_slot_${slot}_extrinsic',
          ),
      ];
      final node = LdpcMinSumCheckNode(
        extrinsic,
        activeMask: activeMask,
        normalizationNumerator: normalizationNumerator,
        normalizationShift: normalizationShift,
        offset: offset,
        name: '${name}_lane_${lane}_check',
      );
      for (var slot = 0; slot < maximumDegree; slot++) {
        updatedMessages.add(node.messages[slot]);
        updatedBeliefs.add(
          saturatingLdpcSignedSum(
            [extrinsic[slot], node.messages[slot]],
            width: llrWidth,
            name: '${name}_lane_${lane}_slot_${slot}_belief',
          ),
        );
      }
    }
    final packedUpdatedBeliefs = updatedBeliefs.rconcat();
    final packedUpdatedMessages = updatedMessages.rconcat();
    beliefUpdateInput <= packedUpdatedBeliefs;
    messageUpdateInput <= packedUpdatedMessages;

    final nextHardBits = <Logic>[];
    for (var variable = 0; variable < code.length; variable++) {
      var bit = hardCodeword[variable];
      for (var slot = 0; slot < slotCount; slot++) {
        final matches = stateStorage.readActiveMask[slot] &
            stateStorage.readVariables[slot].eq(variable);
        bit = mux(matches, updatedBeliefs[slot][-1], bit);
      }
      nextHardBits.add(bit);
    }
    final nextHardCodeword = nextHardBits.rconcat();
    final nextSyndrome = BinaryLinearTransform(
      nextHardCodeword,
      matrix: code.parityCheckMatrix,
      name: '${name}_next_syndrome',
    ).result;
    final inputMessage = _extractMessage(inputHardCodeword, code);
    final nextMessage = _extractMessage(nextHardCodeword, code);
    final inputAccepted = accepted;
    final outputAccepted = outputValid & resultReady;
    final lastStep = step.eq(schedule.stepCount - 1);
    final nextIteration = iteration + Const(1, width: iterationWidth);
    final finalIteration = nextIteration.eq(maxIterations);
    final nextConverged = ~nextSyndrome.or();
    final initializationLast = initializationIndex.eq(initializationCycles - 1);

    canAccept <= state.eq(idleState) & (~outputValid | resultReady);
    resultValid <= outputValid;
    connectPackedPayload(result.data, outputMessage);
    result.start <= outputStart;
    result.last <= outputLast;
    decodedCodeword <= outputCodeword;
    syndrome <= outputSyndrome;
    busy <= state.neq(idleState);
    scheduleStep <= step;
    currentIteration <= iteration;
    stateWriteConflict <= stateStorage.writeConflict;
    status.errorDetected <= outputErrorDetected;
    status.corrected <= outputCorrected;
    status.uncorrectable <= outputUncorrectable;
    status.frameDone <= outputValid & outputLast;
    status.iterationCount <= outputIterations;

    Sequential(localClk, reset: localReset, resetValues: {
      state: idleState,
      outputValid: 0,
      step: 0,
      iteration: 0,
      initializationIndex: 0,
      retainedLlrs: 0,
      hardCodeword: 0,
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
    }, [
      If(outputAccepted, then: [outputValid < 0]),
      If(inputAccepted, then: [
        retainedLlrs < inputFrame.data,
        hardCodeword < inputHardCodeword,
        inputHadError < ~inputClean,
        outputStart < inputFrame.start,
        outputLast < inputFrame.last,
        If(inputClean, then: [
          state < idleState,
          outputValid < 1,
          outputMessage < inputMessage,
          outputCodeword < inputHardCodeword,
          outputSyndrome < inputSyndrome,
          outputErrorDetected < 0,
          outputCorrected < 0,
          outputUncorrectable < 0,
          outputIterations < 0,
        ], orElse: [
          state < initializeState,
          initializationIndex < 0,
          step < 0,
          iteration < 0,
        ]),
      ]),
      If(state.eq(initializeState), then: [
        If(initializationLast, then: [
          state < issueReadState,
          initializationIndex < 0,
        ], orElse: [
          initializationIndex < initializationIndex + 1,
        ]),
      ]),
      If(state.eq(issueReadState), then: [
        state < awaitReadState,
      ]),
      If(state.eq(awaitReadState) & stateStorage.readValid, then: [
        hardCodeword < nextHardCodeword,
        If(lastStep, then: [
          iteration < nextIteration,
          If(nextConverged | finalIteration, then: [
            state < idleState,
            outputValid < 1,
            outputMessage < nextMessage,
            outputCodeword < nextHardCodeword,
            outputSyndrome < nextSyndrome,
            outputErrorDetected < inputHadError,
            outputCorrected < inputHadError & nextConverged,
            outputUncorrectable < ~nextConverged,
            outputIterations < nextIteration,
          ], orElse: [
            step < 0,
            state < issueReadState,
          ]),
        ], orElse: [
          step < step + 1,
          state < issueReadState,
        ]),
      ]),
    ]);
  }

  static Logic _packHardDecisions(List<Logic> llrs) =>
      [for (final llr in llrs) llr[-1]].rconcat();

  static Logic _extractMessage(Logic codeword, LdpcCode code) => [
        for (final position in code.messageColumns) codeword[position],
      ].rconcat();
}

/// Compatible ready/valid shell over [QcLdpcMemoryLayeredMinSumDecoderCore].
class QcLdpcMemoryLayeredMinSumDecoder<In extends Logic, Out extends Logic>
    extends ReadyValidCodecEngineShell<In, Out,
        QcLdpcMemoryLayeredMinSumDecoderCore<In, Out>>
    implements LdpcDecoder<In, Out> {
  @override
  final QcLdpcCode code;
  @override
  final int llrWidth;

  /// Conflict-free layer schedule.
  final QcLdpcLayerSchedule schedule;

  /// Maximum complete layer sweeps.
  final int maxIterations;

  /// Numerator of the normalization factor.
  final int normalizationNumerator;

  /// Power-of-two normalization denominator shift.
  final int normalizationShift;

  /// Offset subtracted from normalized check magnitudes.
  final int offset;

  /// Decoder state-storage recipe.
  final QcLdpcDecoderStateFunctor stateFunctor;
  @override
  LdpcDecoderContract get decoderContract => engine.decoderContract;
  @override
  late final CodecDecodeStatus status;
  @override
  Logic get decodedCodeword => output('decodedCodeword');
  @override
  Logic get syndrome => output('syndrome');
  @override
  Logic get busy => output('busy');

  /// Current schedule-step index.
  Logic get scheduleStep => output('scheduleStep');

  /// Number of complete iterations preceding the current step.
  Logic get currentIteration => output('currentIteration');

  /// Illegal simultaneous initialization and update collision.
  Logic get stateWriteConflict => output('stateWriteConflict');

  /// Attaches ready/valid transport without changing the established API.
  QcLdpcMemoryLayeredMinSumDecoder({
    required super.clk,
    required super.reset,
    required this.code,
    required this.schedule,
    required this.llrWidth,
    required this.maxIterations,
    required super.upstream,
    required super.downstream,
    this.normalizationNumerator = 1,
    this.normalizationShift = 0,
    this.offset = 0,
    this.stateFunctor = registerQcLdpcDecoderStateFunctor,
    super.name = 'qc_ldpc_memory_layered_min_sum_decoder',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'QcLdpcMemoryLayeredMinSumDecoder_'
            'N${code.length}_K${code.messageBits}_Z${code.liftingSize}_'
            'P${schedule.parallelism}_Q${llrWidth}_I${maxIterations}_'
            'A${normalizationNumerator}S${normalizationShift}_O${offset}_'
            'M${stateFunctor.identity}_${code.configurationSignature}_',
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
              QcLdpcMemoryLayeredMinSumDecoderCore<In, Out>(
            clk: clk,
            reset: reset,
            code: code,
            schedule: schedule,
            llrWidth: llrWidth,
            maxIterations: maxIterations,
            accept: accept,
            inputFrame: inputFrame,
            resultSchema: resultSchema,
            consumeResult: consumeResult,
            normalizationNumerator: normalizationNumerator,
            normalizationShift: normalizationShift,
            offset: offset,
            stateFunctor: stateFunctor,
            name: name,
          ),
        ) {
    status = addTypedOutput('status', engine.status.clone)..gets(engine.status);
    addOutput('decodedCodeword', width: code.length) <= engine.decodedCodeword;
    addOutput('syndrome', width: code.parityBits) <= engine.syndrome;
    addOutput('busy') <= engine.busy;
    addOutput('scheduleStep', width: engine.scheduleStep.width) <=
        engine.scheduleStep;
    addOutput('currentIteration', width: engine.currentIteration.width) <=
        engine.currentIteration;
    addOutput('stateWriteConflict') <= engine.stateWriteConflict;
  }
}
