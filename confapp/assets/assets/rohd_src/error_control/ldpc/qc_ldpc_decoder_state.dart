// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// qc_ldpc_decoder_state.dart
// Banked state storage for partially parallel QC-LDPC decoders.
//
// 2026 September 19
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/memory/contracts/memory.dart';
import 'package:rohd_hcl/src/memory/contracts/synchronous_memory.dart';

/// Static timing and physical organization of QC-LDPC decoder state.
@immutable
class QcLdpcDecoderStateContract {
  /// Number of cycles from a request to [QcLdpcDecoderState.readValid].
  final int readLatency;

  /// Number of variable-belief banks.
  final int variableBankCount;

  /// Number of words in each variable-belief bank.
  final int variableBankDepth;

  /// Number of edge-message banks.
  final int messageBankCount;

  /// Number of words in each edge-message bank.
  final int messageBankDepth;

  /// Number of check lanes processed by one schedule step.
  final int parallelism;

  /// Number of padded edge slots in one lane.
  final int slotsPerLane;

  /// Stable backing-memory implementation identity.
  final String memoryIdentity;

  /// Whether same-address writes are forwarded to concurrent reads.
  final bool writeForwarding;

  /// Creates an immutable decoder-state contract.
  const QcLdpcDecoderStateContract({
    required this.readLatency,
    required this.variableBankCount,
    required this.variableBankDepth,
    required this.messageBankCount,
    required this.messageBankDepth,
    required this.parallelism,
    required this.slotsPerLane,
    required this.memoryIdentity,
    required this.writeForwarding,
  });

  /// Number of padded edge slots transferred per step.
  int get slotCount => parallelism * slotsPerLane;
}

/// Common interface implemented by QC-LDPC decoder-state backings.
abstract interface class QcLdpcDecoderState {
  /// Static storage and timing contract.
  QcLdpcDecoderStateContract get stateContract;

  /// High when [readBeliefs], [readMessages], and [readActiveMask] are valid.
  Logic get readValid;

  /// Beliefs selected by the requested schedule step, lane-major.
  List<Logic> get readBeliefs;

  /// Check-to-variable messages selected by the requested step, lane-major.
  List<Logic> get readMessages;

  /// Expanded variable identities selected by the requested step.
  List<Logic> get readVariables;

  /// Tanner-edge identities selected by the requested step.
  List<Logic> get readEdges;

  /// One bit per lane-major slot indicating a real Tanner edge.
  Logic get readActiveMask;

  /// High when initialization and scheduled update target one stored word.
  Logic get writeConflict;
}

/// Builder signature for a replaceable QC-LDPC state implementation.
typedef QcLdpcDecoderStateBuilder = QcLdpcDecoderState Function({
  required Logic clk,
  required Logic reset,
  required QcLdpcLayerSchedule schedule,
  required int llrWidth,
  required Logic readEnable,
  required Logic readStep,
  required Logic updateEnable,
  required Logic updateStep,
  required Logic updateBeliefs,
  required Logic updateMessages,
  required Logic beliefInitializeEnable,
  required Logic beliefInitializeVariable,
  required Logic beliefInitializeData,
  required Logic messageInitializeEnable,
  required Logic messageInitializeEdge,
  required Logic messageInitializeData,
  required String name,
});

/// Callable descriptor for selecting a QC-LDPC state implementation.
@immutable
class QcLdpcDecoderStateFunctor {
  /// Stable implementation identity.
  final String identity;

  /// One-cycle synchronous-memory implementation used for every bank.
  final SynchronousMemoryFunctor memoryFunctor;

  /// Creates a state implementation descriptor.
  const QcLdpcDecoderStateFunctor({
    required this.identity,
    required this.memoryFunctor,
  });

  /// Builds banked state storage on the supplied transaction signals.
  QcLdpcDecoderState call({
    required Logic clk,
    required Logic reset,
    required QcLdpcLayerSchedule schedule,
    required int llrWidth,
    required Logic readEnable,
    required Logic readStep,
    required Logic updateEnable,
    required Logic updateStep,
    required Logic updateBeliefs,
    required Logic updateMessages,
    required Logic beliefInitializeEnable,
    required Logic beliefInitializeVariable,
    required Logic beliefInitializeData,
    required Logic messageInitializeEnable,
    required Logic messageInitializeEdge,
    required Logic messageInitializeData,
    String name = 'qc_ldpc_decoder_state',
  }) =>
      QcLdpcBankedDecoderState(
        clk: clk,
        reset: reset,
        schedule: schedule,
        llrWidth: llrWidth,
        readEnable: readEnable,
        readStep: readStep,
        updateEnable: updateEnable,
        updateStep: updateStep,
        updateBeliefs: updateBeliefs,
        updateMessages: updateMessages,
        beliefInitializeEnable: beliefInitializeEnable,
        beliefInitializeVariable: beliefInitializeVariable,
        beliefInitializeData: beliefInitializeData,
        messageInitializeEnable: messageInitializeEnable,
        messageInitializeEdge: messageInitializeEdge,
        messageInitializeData: messageInitializeData,
        memoryFunctor: memoryFunctor,
        name: name,
      );
}

/// Register-backed reference QC-LDPC state implementation.
const registerQcLdpcDecoderStateFunctor = QcLdpcDecoderStateFunctor(
  identity: 'registerQcLdpcDecoderState',
  memoryFunctor: synchronousRegisterFileFunctor,
);

/// Creates a banked QC-LDPC state functor from a synchronous-memory backing.
QcLdpcDecoderStateFunctor synchronousMemoryQcLdpcDecoderStateFunctor({
  required SynchronousMemoryFunctor memoryFunctor,
}) =>
    QcLdpcDecoderStateFunctor(
      identity: 'bankedQcLdpcDecoderState_${memoryFunctor.identity}',
      memoryFunctor: memoryFunctor,
    );

typedef _StateSlotSelection = ({
  Logic valid,
  Logic edge,
  Logic variable,
  Logic variableBank,
  Logic variableAddress,
  Logic messageBank,
  Logic messageAddress,
});

/// Conflict-free banked variable-belief and edge-message storage.
///
/// A read request names one [QcLdpcLayerSchedule] step. One cycle later the
/// module returns all padded lane slots for that step. An update writes the
/// corresponding slots. Separate initialization ports permit sequential
/// loading of channel beliefs and clearing or restoring edge messages without
/// assuming that a target SRAM supports storage reset.
///
/// Each physical bank has one read and one write port. Explicit forwarding
/// makes concurrent same-address writes visible in the response, independent
/// of the backing memory's read-first behavior.
/// {@category Error Control}
class QcLdpcBankedDecoderState extends Module implements QcLdpcDecoderState {
  /// Conflict-free schedule defining every bank and address mapping.
  final QcLdpcLayerSchedule schedule;

  /// Width of every signed belief and message.
  final int llrWidth;

  /// Backing implementation instantiated independently for each physical bank.
  final SynchronousMemoryFunctor memoryFunctor;

  @override
  late final QcLdpcDecoderStateContract stateContract =
      QcLdpcDecoderStateContract(
    readLatency: 1,
    variableBankCount: schedule.variableBankCount,
    variableBankDepth: schedule.variableBankDepth,
    messageBankCount: schedule.messageBankCount,
    messageBankDepth: schedule.messageBankDepth,
    parallelism: schedule.parallelism,
    slotsPerLane: _maximumCheckDegree(schedule.code),
    memoryIdentity: memoryFunctor.identity,
    writeForwarding: true,
  );

  @override
  Logic get readValid => output('readValid');

  @override
  late final List<Logic> readBeliefs;

  @override
  late final List<Logic> readMessages;

  @override
  late final List<Logic> readVariables;

  @override
  late final List<Logic> readEdges;

  @override
  Logic get readActiveMask => output('readActiveMask');

  @override
  Logic get writeConflict => output('writeConflict');

  /// Creates banked decoder-state storage.
  QcLdpcBankedDecoderState({
    required Logic clk,
    required Logic reset,
    required this.schedule,
    required this.llrWidth,
    required Logic readEnable,
    required Logic readStep,
    required Logic updateEnable,
    required Logic updateStep,
    required Logic updateBeliefs,
    required Logic updateMessages,
    required Logic beliefInitializeEnable,
    required Logic beliefInitializeVariable,
    required Logic beliefInitializeData,
    required Logic messageInitializeEnable,
    required Logic messageInitializeEdge,
    required Logic messageInitializeData,
    this.memoryFunctor = synchronousRegisterFileFunctor,
    super.name = 'qc_ldpc_banked_decoder_state',
  }) : super(
          definitionName: 'QcLdpcBankedDecoderState_'
              'N${schedule.code.length}_Z${schedule.code.liftingSize}_'
              'P${schedule.parallelism}_Q${llrWidth}_'
              'M${memoryFunctor.identity}_'
              '${schedule.code.configurationSignature}',
        ) {
    if (llrWidth < 3) {
      throw ArgumentError.value(
          llrWidth, 'llrWidth', 'Must be at least three.');
    }
    final stepWidth = max(1, schedule.stepCount.log2Ceil);
    final variableWidth = max(1, schedule.code.length.log2Ceil);
    final edgeWidth = max(1, schedule.code.edgeCount.log2Ceil);
    final slotCount = stateContract.slotCount;
    final packedUpdateWidth = slotCount * llrWidth;
    if (readStep.width != stepWidth) {
      throw PortWidthMismatchException(readStep, stepWidth);
    }
    if (updateStep.width != stepWidth) {
      throw PortWidthMismatchException(updateStep, stepWidth);
    }
    if (updateBeliefs.width != packedUpdateWidth) {
      throw PortWidthMismatchException(updateBeliefs, packedUpdateWidth);
    }
    if (updateMessages.width != packedUpdateWidth) {
      throw PortWidthMismatchException(updateMessages, packedUpdateWidth);
    }
    if (beliefInitializeVariable.width != variableWidth) {
      throw PortWidthMismatchException(
        beliefInitializeVariable,
        variableWidth,
      );
    }
    if (messageInitializeEdge.width != edgeWidth) {
      throw PortWidthMismatchException(messageInitializeEdge, edgeWidth);
    }
    if (beliefInitializeData.width != llrWidth) {
      throw PortWidthMismatchException(beliefInitializeData, llrWidth);
    }
    if (messageInitializeData.width != llrWidth) {
      throw PortWidthMismatchException(messageInitializeData, llrWidth);
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    readEnable = addInput('readEnable', readEnable);
    readStep = addInput('readStep', readStep, width: stepWidth);
    updateEnable = addInput('updateEnable', updateEnable);
    updateStep = addInput('updateStep', updateStep, width: stepWidth);
    updateBeliefs = addInput(
      'updateBeliefs',
      updateBeliefs,
      width: packedUpdateWidth,
    );
    updateMessages = addInput(
      'updateMessages',
      updateMessages,
      width: packedUpdateWidth,
    );
    beliefInitializeEnable =
        addInput('beliefInitializeEnable', beliefInitializeEnable);
    beliefInitializeVariable = addInput(
      'beliefInitializeVariable',
      beliefInitializeVariable,
      width: variableWidth,
    );
    beliefInitializeData = addInput(
      'beliefInitializeData',
      beliefInitializeData,
      width: llrWidth,
    );
    messageInitializeEnable =
        addInput('messageInitializeEnable', messageInitializeEnable);
    messageInitializeEdge = addInput(
      'messageInitializeEdge',
      messageInitializeEdge,
      width: edgeWidth,
    );
    messageInitializeData = addInput(
      'messageInitializeData',
      messageInitializeData,
      width: llrWidth,
    );
    final readValidOutput = addOutput('readValid');
    final readActiveMaskOutput = addOutput('readActiveMask', width: slotCount);
    final writeConflictOutput = addOutput('writeConflict');
    readBeliefs = [
      for (var slot = 0; slot < slotCount; slot++)
        addOutput('readBelief$slot', width: llrWidth),
    ];
    readMessages = [
      for (var slot = 0; slot < slotCount; slot++)
        addOutput('readMessage$slot', width: llrWidth),
    ];
    readVariables = [
      for (var slot = 0; slot < slotCount; slot++)
        addOutput('readVariable$slot', width: variableWidth),
    ];
    readEdges = [
      for (var slot = 0; slot < slotCount; slot++)
        addOutput('readEdge$slot', width: edgeWidth),
    ];

    final readSelections = _selectScheduleSlots(
      readStep,
      schedule,
      stateContract.slotsPerLane,
      '${name}_read',
    );
    final updateSelections = _selectScheduleSlots(
      updateStep,
      schedule,
      stateContract.slotsPerLane,
      '${name}_update',
    );
    final variableBankWidth = max(1, schedule.variableBankCount.log2Ceil);
    final variableAddressWidth = max(1, schedule.variableBankDepth.log2Ceil);
    final messageBankWidth = max(1, schedule.messageBankCount.log2Ceil);
    final messageAddressWidth = max(1, schedule.messageBankDepth.log2Ceil);

    final variableBankByIndex = [
      for (var variable = 0; variable < schedule.code.length; variable++)
        _variableBank(schedule, variable),
    ];
    final variableAddressByIndex = [
      for (var variable = 0; variable < schedule.code.length; variable++)
        _variableAddress(schedule, variable),
    ];
    final messageBankByEdge = List<int>.filled(schedule.code.edgeCount, 0);
    final messageAddressByEdge = List<int>.filled(schedule.code.edgeCount, 0);
    for (final step in schedule.steps) {
      for (final edge in step.laneEdges.expand((lane) => lane)) {
        messageBankByEdge[edge.edgeIndex] = edge.messageBank;
        messageAddressByEdge[edge.edgeIndex] = edge.messageAddress;
      }
    }
    final initializeVariableBank = _selectConstant(
      beliefInitializeVariable,
      variableBankByIndex,
      width: variableBankWidth,
      name: '${name}_initialize_variable_bank',
    );
    final initializeVariableAddress = _selectConstant(
      beliefInitializeVariable,
      variableAddressByIndex,
      width: variableAddressWidth,
      name: '${name}_initialize_variable_address',
    );
    final initializeMessageBank = _selectConstant(
      messageInitializeEdge,
      messageBankByEdge,
      width: messageBankWidth,
      name: '${name}_initialize_message_bank',
    );
    final initializeMessageAddress = _selectConstant(
      messageInitializeEdge,
      messageAddressByEdge,
      width: messageAddressWidth,
      name: '${name}_initialize_message_address',
    );

    final variableWrites = [
      for (var bank = 0; bank < schedule.variableBankCount; bank++)
        DataPortInterface(llrWidth, variableAddressWidth),
    ];
    final variableReads = [
      for (var bank = 0; bank < schedule.variableBankCount; bank++)
        SynchronousReadDataPortInterface(llrWidth, variableAddressWidth),
    ];
    final messageWrites = [
      for (var bank = 0; bank < schedule.messageBankCount; bank++)
        DataPortInterface(llrWidth, messageAddressWidth),
    ];
    final messageReads = [
      for (var bank = 0; bank < schedule.messageBankCount; bank++)
        SynchronousReadDataPortInterface(llrWidth, messageAddressWidth),
    ];
    final updateBeliefValues = [
      for (var slot = 0; slot < slotCount; slot++)
        updateBeliefs.slice(
          (slot + 1) * llrWidth - 1,
          slot * llrWidth,
        ),
    ];
    final updateMessageValues = [
      for (var slot = 0; slot < slotCount; slot++)
        updateMessages.slice(
          (slot + 1) * llrWidth - 1,
          slot * llrWidth,
        ),
    ];

    for (var bank = 0; bank < schedule.variableBankCount; bank++) {
      final readHits = [
        for (final selection in readSelections)
          selection.valid & selection.variableBank.eq(bank),
      ];
      variableReads[bank].en <= readEnable & readHits.concat().or();
      variableReads[bank].addr <=
          _selectByHits(
            readHits,
            [for (final selection in readSelections) selection.variableAddress],
            width: variableAddressWidth,
            name: '${name}_variable_bank_${bank}_read_address',
          );

      final updateHits = [
        for (final selection in updateSelections)
          selection.valid & selection.variableBank.eq(bank),
      ];
      final updateHit = updateEnable & updateHits.concat().or();
      final initializeHit = beliefInitializeEnable &
          initializeVariableBank.eq(Const(bank, width: variableBankWidth));
      variableWrites[bank].en <= initializeHit | updateHit;
      variableWrites[bank].addr <=
          mux(
            initializeHit,
            initializeVariableAddress,
            _selectByHits(
              updateHits,
              [
                for (final selection in updateSelections)
                  selection.variableAddress,
              ],
              width: variableAddressWidth,
              name: '${name}_variable_bank_${bank}_update_address',
            ),
          );
      variableWrites[bank].data <=
          mux(
            initializeHit,
            beliefInitializeData,
            _selectByHits(
              updateHits,
              updateBeliefValues,
              width: llrWidth,
              name: '${name}_variable_bank_${bank}_update_data',
            ),
          );
      memoryFunctor(
        clk: localClk,
        reset: localReset,
        writePorts: [variableWrites[bank]],
        readPorts: [variableReads[bank]],
        entryCount: schedule.variableBankDepth,
        readLatency: 1,
        readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
        name: '${name}_variable_bank_$bank',
      );
    }

    for (var bank = 0; bank < schedule.messageBankCount; bank++) {
      final readHits = [
        for (final selection in readSelections)
          selection.valid & selection.messageBank.eq(bank),
      ];
      messageReads[bank].en <= readEnable & readHits.concat().or();
      messageReads[bank].addr <=
          _selectByHits(
            readHits,
            [for (final selection in readSelections) selection.messageAddress],
            width: messageAddressWidth,
            name: '${name}_message_bank_${bank}_read_address',
          );

      final updateHits = [
        for (final selection in updateSelections)
          selection.valid & selection.messageBank.eq(bank),
      ];
      final updateHit = updateEnable & updateHits.concat().or();
      final initializeHit = messageInitializeEnable &
          initializeMessageBank.eq(Const(bank, width: messageBankWidth));
      messageWrites[bank].en <= initializeHit | updateHit;
      messageWrites[bank].addr <=
          mux(
            initializeHit,
            initializeMessageAddress,
            _selectByHits(
              updateHits,
              [
                for (final selection in updateSelections)
                  selection.messageAddress,
              ],
              width: messageAddressWidth,
              name: '${name}_message_bank_${bank}_update_address',
            ),
          );
      messageWrites[bank].data <=
          mux(
            initializeHit,
            messageInitializeData,
            _selectByHits(
              updateHits,
              updateMessageValues,
              width: llrWidth,
              name: '${name}_message_bank_${bank}_update_data',
            ),
          );
      memoryFunctor(
        clk: localClk,
        reset: localReset,
        writePorts: [messageWrites[bank]],
        readPorts: [messageReads[bank]],
        entryCount: schedule.messageBankDepth,
        readLatency: 1,
        readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
        name: '${name}_message_bank_$bank',
      );
    }

    final conflictBits = <Logic>[];
    for (var slot = 0; slot < slotCount; slot++) {
      final readSelection = readSelections[slot];
      final delayedValid = flop(
        localClk,
        readEnable & readSelection.valid,
        reset: localReset,
      );
      final delayedVariableBank = flop(
        localClk,
        readSelection.variableBank,
        en: readEnable,
        reset: localReset,
      );
      final delayedMessageBank = flop(
        localClk,
        readSelection.messageBank,
        en: readEnable,
        reset: localReset,
      );
      final delayedVariable = flop(
        localClk,
        readSelection.variable,
        en: readEnable,
        reset: localReset,
      );
      final delayedEdge = flop(
        localClk,
        readSelection.edge,
        en: readEnable,
        reset: localReset,
      );

      Logic beliefBypass = Const(0, width: llrWidth);
      Logic beliefCollision = Const(0);
      Logic messageBypass = Const(0, width: llrWidth);
      Logic messageCollision = Const(0);
      for (var updateSlot = 0; updateSlot < slotCount; updateSlot++) {
        final updateSelection = updateSelections[updateSlot];
        final beliefHit = updateEnable &
            updateSelection.valid &
            readSelection.variableBank.eq(updateSelection.variableBank) &
            readSelection.variableAddress.eq(updateSelection.variableAddress);
        beliefBypass = mux(
          beliefHit,
          updateBeliefValues[updateSlot],
          beliefBypass,
        );
        beliefCollision = beliefCollision | beliefHit;
        final messageHit = updateEnable &
            updateSelection.valid &
            readSelection.messageBank.eq(updateSelection.messageBank) &
            readSelection.messageAddress.eq(updateSelection.messageAddress);
        messageBypass = mux(
          messageHit,
          updateMessageValues[updateSlot],
          messageBypass,
        );
        messageCollision = messageCollision | messageHit;
      }
      final beliefInitializeHit = beliefInitializeEnable &
          readSelection.variableBank.eq(initializeVariableBank) &
          readSelection.variableAddress.eq(initializeVariableAddress);
      beliefBypass =
          mux(beliefInitializeHit, beliefInitializeData, beliefBypass);
      beliefCollision = beliefCollision | beliefInitializeHit;
      final messageInitializeHit = messageInitializeEnable &
          readSelection.messageBank.eq(initializeMessageBank) &
          readSelection.messageAddress.eq(initializeMessageAddress);
      messageBypass =
          mux(messageInitializeHit, messageInitializeData, messageBypass);
      messageCollision = messageCollision | messageInitializeHit;

      final delayedBeliefCollision = flop(
        localClk,
        readEnable & readSelection.valid & beliefCollision,
        reset: localReset,
      );
      final delayedMessageCollision = flop(
        localClk,
        readEnable & readSelection.valid & messageCollision,
        reset: localReset,
      );
      final delayedBeliefBypass = flop(
        localClk,
        beliefBypass,
        en: readEnable & readSelection.valid,
        reset: localReset,
      );
      final delayedMessageBypass = flop(
        localClk,
        messageBypass,
        en: readEnable & readSelection.valid,
        reset: localReset,
      );
      final beliefResponse = [
        for (final port in variableReads) port.data,
      ].selectIndex(delayedVariableBank);
      final messageResponse = [
        for (final port in messageReads) port.data,
      ].selectIndex(delayedMessageBank);
      readBeliefs[slot] <=
          mux(
            delayedValid,
            mux(delayedBeliefCollision, delayedBeliefBypass, beliefResponse),
            Const(0, width: llrWidth),
          );
      readMessages[slot] <=
          mux(
            delayedValid,
            mux(delayedMessageCollision, delayedMessageBypass, messageResponse),
            Const(0, width: llrWidth),
          );
      readVariables[slot] <= delayedVariable;
      readEdges[slot] <= delayedEdge;
    }

    final delayedActiveMask = flop(
      localClk,
      [for (final selection in readSelections) selection.valid].rconcat(),
      en: readEnable,
      reset: localReset,
    );
    readValidOutput <= flop(localClk, readEnable, reset: localReset);
    readActiveMaskOutput <= delayedActiveMask;

    for (final updateSelection in updateSelections) {
      conflictBits.addAll([
        beliefInitializeEnable &
            updateEnable &
            updateSelection.valid &
            initializeVariableBank.eq(updateSelection.variableBank) &
            initializeVariableAddress.eq(updateSelection.variableAddress),
        messageInitializeEnable &
            updateEnable &
            updateSelection.valid &
            initializeMessageBank.eq(updateSelection.messageBank) &
            initializeMessageAddress.eq(updateSelection.messageAddress),
      ]);
    }
    writeConflictOutput <= conflictBits.concat().or();
  }

  static List<_StateSlotSelection> _selectScheduleSlots(
    Logic step,
    QcLdpcLayerSchedule schedule,
    int slotsPerLane,
    String name,
  ) {
    final edgeWidth = max(1, schedule.code.edgeCount.log2Ceil);
    final variableWidth = max(1, schedule.code.length.log2Ceil);
    final variableBankWidth = max(1, schedule.variableBankCount.log2Ceil);
    final variableAddressWidth = max(1, schedule.variableBankDepth.log2Ceil);
    final messageBankWidth = max(1, schedule.messageBankCount.log2Ceil);
    final messageAddressWidth = max(1, schedule.messageBankDepth.log2Ceil);
    return [
      for (var lane = 0; lane < schedule.parallelism; lane++)
        for (var slot = 0; slot < slotsPerLane; slot++)
          (
            valid: _selectConstant(
              step,
              [
                for (final scheduledStep in schedule.steps)
                  if (slot < scheduledStep.laneEdges[lane].length) 1 else 0,
              ],
              width: 1,
              name: '${name}_lane_${lane}_slot_${slot}_valid',
            ),
            edge: _selectConstant(
              step,
              [
                for (final scheduledStep in schedule.steps)
                  if (slot < scheduledStep.laneEdges[lane].length)
                    scheduledStep.laneEdges[lane][slot].edgeIndex
                  else
                    0,
              ],
              width: edgeWidth,
              name: '${name}_lane_${lane}_slot_${slot}_edge',
            ),
            variable: _selectConstant(
              step,
              [
                for (final scheduledStep in schedule.steps)
                  if (slot < scheduledStep.laneEdges[lane].length)
                    scheduledStep.laneEdges[lane][slot].variableIndex
                  else
                    0,
              ],
              width: variableWidth,
              name: '${name}_lane_${lane}_slot_${slot}_variable',
            ),
            variableBank: _selectConstant(
              step,
              [
                for (final scheduledStep in schedule.steps)
                  if (slot < scheduledStep.laneEdges[lane].length)
                    scheduledStep.laneEdges[lane][slot].variableBank
                  else
                    0,
              ],
              width: variableBankWidth,
              name: '${name}_lane_${lane}_slot_${slot}_variable_bank',
            ),
            variableAddress: _selectConstant(
              step,
              [
                for (final scheduledStep in schedule.steps)
                  if (slot < scheduledStep.laneEdges[lane].length)
                    scheduledStep.laneEdges[lane][slot].variableAddress
                  else
                    0,
              ],
              width: variableAddressWidth,
              name: '${name}_lane_${lane}_slot_${slot}_variable_address',
            ),
            messageBank: _selectConstant(
              step,
              [
                for (final scheduledStep in schedule.steps)
                  if (slot < scheduledStep.laneEdges[lane].length)
                    scheduledStep.laneEdges[lane][slot].messageBank
                  else
                    0,
              ],
              width: messageBankWidth,
              name: '${name}_lane_${lane}_slot_${slot}_message_bank',
            ),
            messageAddress: _selectConstant(
              step,
              [
                for (final scheduledStep in schedule.steps)
                  if (slot < scheduledStep.laneEdges[lane].length)
                    scheduledStep.laneEdges[lane][slot].messageAddress
                  else
                    0,
              ],
              width: messageAddressWidth,
              name: '${name}_lane_${lane}_slot_${slot}_message_address',
            ),
          ),
    ];
  }

  static Logic _selectConstant(
    Logic selector,
    List<int> values, {
    required int width,
    required String name,
  }) {
    Logic selected = Const(values.last, width: width);
    for (var index = values.length - 2; index >= 0; index--) {
      selected = mux(
        selector.eq(Const(index, width: selector.width)),
        Const(values[index], width: width),
        selected,
      );
    }
    return selected.named(name);
  }

  static Logic _selectByHits(
    List<Logic> hits,
    List<Logic> values, {
    required int width,
    required String name,
  }) {
    Logic selected = Const(0, width: width);
    for (var index = 0; index < hits.length; index++) {
      selected = mux(hits[index], values[index], selected);
    }
    return selected.named(name);
  }

  static int _variableBank(QcLdpcLayerSchedule schedule, int variable) {
    final baseColumn = variable ~/ schedule.code.liftingSize;
    final localColumn = variable % schedule.code.liftingSize;
    return baseColumn * schedule.parallelism +
        localColumn % schedule.parallelism;
  }

  static int _variableAddress(QcLdpcLayerSchedule schedule, int variable) {
    final localColumn = variable % schedule.code.liftingSize;
    return localColumn ~/ schedule.parallelism;
  }

  static int _maximumCheckDegree(QcLdpcCode code) =>
      code.checkDegrees.reduce(max);
}
